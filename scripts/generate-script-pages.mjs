// Generates React component pages + routes AND Markdown docs (docs/scripts) from comment headers of scripts in public/scripts
// Runs automatically in npm prebuild
import { promises as fs } from 'fs'
import path from 'path'
import url from 'url'

const __dirname = path.dirname(url.fileURLToPath(import.meta.url))

async function readDirSafe(dir) {
  try {
    return await fs.readdir(dir, { withFileTypes: true })
  } catch (e) {
    return []
  }
}

async function ensureDir(dir) {
  await fs.mkdir(dir, { recursive: true })
}

export function extractHeaderComments(content) {
  const lines = content.split(/\r?\n/)
  const result = []
  let started = false
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    if (i === 0 && line.startsWith('#!')) {
      // shebang, ignore and continue
      continue
    }
    if (line.trim().startsWith('#')) {
      // collect consecutive comment lines only at the top
      const cleaned = line.replace(/^\s*#\s?/, '')
      result.push(cleaned)
      started = true
      continue
    }
    // stop when we leave the initial comment block (if it started)
    if (started) break
    // if not started yet and encounter blank line, keep skipping
    if (line.trim() === '') continue
    // non-comment content before any comments: stop
    break
  }
  // Trim trailing empty lines
  while (result.length && result[result.length - 1].trim() === '') result.pop()
  return result.join('\n')
}

export function extractPrintUsage(content) {
  // Extract content from print_usage() function's heredoc
  const lines = content.split(/\r?\n/)
  const result = []
  let inUsageFunction = false
  let inHeredoc = false

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]

    // Start of print_usage function
    if (line.match(/^\s*print_usage\(\)\s*\{/)) {
      inUsageFunction = true
      continue
    }

    // Inside print_usage function
    if (inUsageFunction) {
      // Start of heredoc
      if (line.match(/cat\s*<<'?USAGE'?/)) {
        inHeredoc = true
        continue
      }

      // End of heredoc
      if (inHeredoc && line.trim() === 'USAGE') {
        break
      }

      // Collect heredoc content
      if (inHeredoc) {
        result.push(line)
      }
    }
  }

  return result.join('\n')
}

// Parses a print_usage text into a command spec for the interactive InstallCommand builder.
// Returns { prefix, dashes, items } or null when nothing useful was found.
// Each item: { kind: 'arg'|'option', name, value?, equals?, required?, description? }
function parseUsageSpec(usage, base) {
  if (!usage) return null
  const lines = usage.split(/\r?\n/)
  const synopsis = lines.find((l) => l.trim() !== '') || ''

  // 1) Option lines anywhere in the body: "  --flag[=| ]<placeholder>  description"
  const optionRe = /^\s+(?:-\w,\s+)?(--[a-zA-Z][\w-]*)(?:,\s*-\w)?(?:[= ](<[^>]+>|[A-Z]{2,}))?(?:\s+(.+))?$/
  const argDescRe = /^\s+<([^>\s]+)>\s+(.+)$/
  const options = new Map() // flag -> { value, description }
  const argDescs = new Map()
  for (let i = 1; i < lines.length; i++) {
    const argMatch = lines[i].match(argDescRe)
    if (argMatch) {
      argDescs.set(argMatch[1], argMatch[2].trim())
      continue
    }
    const m = lines[i].match(optionRe)
    if (!m) continue
    const [, flag, placeholder, desc] = m
    if (flag === '--help' || options.has(flag)) continue
    let description = (desc || '').trim()
    // "--manifest [--version <version>]" style: not a description, ignore it
    if (description.startsWith('[')) description = ''
    // Description may sit on the next (continuation) line
    if (!description && lines[i + 1] && /^\s{4,}\S/.test(lines[i + 1]) && !/^\s+-/.test(lines[i + 1])) {
      description = lines[i + 1].trim()
    }
    options.set(flag, {
      value: placeholder ? placeholder.replace(/^</, '').replace(/>$/, '') : null,
      description,
    })
  }

  // 2) Synopsis tokens define order and which items are required (outside [...])
  const items = []
  const seen = new Set()
  let depth = 0
  const tokenRe = /(\[)|(\])|(--[a-zA-Z][\w-]*)(?:[= ]<([^>\s]+)>)?|<([^>\s]+)>/g
  let m
  while ((m = tokenRe.exec(synopsis))) {
    if (m[1]) depth++
    else if (m[2]) depth = Math.max(0, depth - 1)
    else if (m[3]) {
      const flag = m[3]
      if (flag === '--help' || seen.has(flag)) continue
      seen.add(flag)
      const info = options.get(flag) || { value: m[4] || null, description: '' }
      items.push({
        kind: 'option',
        name: flag,
        value: info.value || m[4] || null,
        equals: usage.includes(`${flag}=`),
        required: depth === 0,
        description: info.description,
      })
    } else if (m[5]) {
      const name = m[5]
      if (seen.has(name)) continue
      seen.add(name)
      items.push({ kind: 'arg', name, required: depth === 0, description: argDescs.get(name) || '' })
    }
  }

  // 3) Remaining documented options (not mentioned in the synopsis) are optional
  for (const [flag, info] of options) {
    if (seen.has(flag)) continue
    items.push({
      kind: 'option',
      name: flag,
      value: info.value,
      equals: usage.includes(`${flag}=`),
      required: false,
      description: info.description,
    })
  }

  if (items.length === 0) return null
  // load.sh is the loader itself: its args attach directly, without the "-- " separator
  const isLoader = base === 'load'
  return {
    prefix: isLoader ? 'load.sh' : `load.sh ${base}`,
    dashes: !isLoader,
    items,
  }
}

function htmlEscape(s) {
  return s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
}

// Short description of a script: the first header line without its "<name>.sh: " prefix,
// plus the indented lines that continue it
export function extractDescription(header, name) {
  const lines = header.split(/\r?\n/)
  const first = lines.findIndex((l) => l.trim() !== '')
  if (first === -1) return name
  const parts = [lines[first].trim()]
  for (let i = first + 1; i < lines.length && /^\s+\S/.test(lines[i]); i++) parts.push(lines[i].trim())
  return parts.join(' ').replace(`${name}: `, '')
}

// The docs are published on opensource.byjg.com, where Markdown is parsed as MDX:
// outside a code fence a raw "<" or "{" breaks the build
function mdxEscape(s) {
  return s.replaceAll('<', '&lt;').replaceAll('{', '&#123;')
}

function buildDocMd({ base, name, description, documentation }) {
  // load.sh is the loader itself: there is no "load.sh load" to show
  const command = base === 'load' ? '' : `\`\`\`bash\nload.sh ${base}\n\`\`\`\n\n`
  return `---
# Auto-generated from public/scripts/${name} — Do not edit.
description: ${JSON.stringify(description)}
---

# ${base}

${mdxEscape(description)}

${command}## Usage

\`\`\`text
${documentation}
\`\`\`

[Script page](https://shellscript.download/scripts/${base}) · [Source](https://github.com/byjg/shellscript-download/blob/main/public/scripts/${name}) · [Changelog](https://shellscript.download/scripts/${base}.changelog.txt)
`
}

function buildDocIndexMd(items) {
  const rows = items
    .map(({ base, description }) => `| [${base}](${base}.md) | ${mdxEscape(description)} |`)
    .join('\n')
  return `---
# Auto-generated from public/scripts/*.sh — Do not edit.
description: "Every script available through load.sh"
---

# Scripts

Run any of them with \`load.sh <script>\`.

| Script | Description |
|---|---|
${rows}
`
}

// function buildHtml({ title, bodyText }) {
//   const pre = `<pre style="white-space: pre-wrap; font-family: ui-monospace, monospace; background:#0b1020; color:#e5e7eb; padding:1rem; border-radius:.5rem;">${htmlEscape(bodyText)}</pre>`
//   return `<!doctype html>
// <html lang="en">
// <head>
//   <meta charset="utf-8" />
//   <meta name="viewport" content="width=device-width, initial-scale=1" />
//   <title>${title}</title>
//   <meta name="description" content="${htmlEscape(title)}" />
//   <style>
//     body{margin:0; padding:2rem; font-family: ui-sans-serif, system-ui, -apple-system, Segoe UI, Roboto, Ubuntu, Cantarell, Noto Sans, Helvetica Neue, Arial, \"Apple Color Emoji\", \"Segoe UI Emoji\"; background:#0a0a0a; color:#fafafa}
//     a{color:#60a5fa}
//     .container{max-width: 900px; margin: 0 auto}
//     h1{font-size: 1.5rem; margin: 0 0 1rem}
//   </style>
// </head>
// <body>
//   <div class="container">
//     <a href="/">← Home</a>
//     <h1>${title}</h1>
//     ${pre}
//   </div>
// </body>
// </html>`
// }

function makeComponentName(base) {
  const safe = base.replace(/[^a-zA-Z0-9_$]/g, '_')
  return `Script_${safe}`
}

function buildComponentTsx({ title, bodyText, base, spec }) {
  const compName = makeComponentName(base)
  const escaped = bodyText || 'No header comments found.'
  const specAttr = spec ? ` spec={${JSON.stringify(spec)}}` : ''
  return `// ------------------------------------------------------------------------------------
// Auto-generated from public/scripts/${base}.sh — Do not edit.
// ------------------------------------------------------------------------------------

import { Link } from "react-router-dom";
import { InstallCommand } from "@/components/InstallCommand.tsx";
import { BadgeEmbed } from "@/components/BadgeEmbed.tsx";
import { Footer } from "@/components/Footer.tsx";
import { Terminal } from "lucide-react";

export default function ${compName}() {
  return (
    <div className="min-h-screen bg-(--gradient-hero)">
      <div style={{maxWidth: 900, margin: "0 auto", padding: "2rem"}}>
        <header className="mb-4 text-center">
          <div className="inline-flex items-center gap-3 rounded-full border border-border bg-card/50 px-6 py-2 backdrop-blur-xs">
            <Terminal className="h-5 w-5 text-accent" />
            <span className="font-mono text-sm font-medium text-foreground">shellscript.download</span>
          </div>
        </header>
        <Link to="/" className="text-accent hover:text-accent/80 transition-colors">← Home</Link>
        <h1 className="text-foreground" style={{fontSize: "1.5rem", margin: "1rem 0"}}>${title}</h1>
        <InstallCommand command="load.sh ${base}"${specAttr} />
        <pre style={{whiteSpace: 'pre-wrap', fontFamily: 'var(--font-mono)', background: '#0b1020', color: '#e5e7eb', padding: '1rem', borderRadius: '.5rem', marginTop: '1rem'}}>{` + "`" + escaped.replace(/`/g, '\\`') + "`" + `}</pre>
        <p style={{marginTop: '.5rem'}}><a href="/scripts/${base}.changelog.txt" className="text-accent hover:text-accent/80 transition-colors">Changelog</a></p>
        <BadgeEmbed script="${base}" />
        <Footer />
      </div>
    </div>
  );
}
`
}

async function generate() {
  const repoRoot = path.resolve(__dirname, '..')
  const publicScriptsDir = path.join(repoRoot, 'public', 'scripts')
  const srcGeneratedDir = path.join(repoRoot, 'src', 'generated')
  const srcPagesScriptsDir = path.join(srcGeneratedDir, 'scripts')
  const docsScriptsDir = path.join(repoRoot, 'docs', 'scripts')

  // src/generated holds generated files only, and is not committed: start clean as well
  await fs.rm(srcGeneratedDir, { recursive: true, force: true })
  await ensureDir(srcPagesScriptsDir)

  // docs/scripts holds generated files only: start clean so a removed script leaves no page behind
  await fs.rm(docsScriptsDir, { recursive: true, force: true })
  await ensureDir(docsScriptsDir)

  const entries = await readDirSafe(publicScriptsDir)
  const routeItems = []
  const listItems = []
  const docItems = []
  let count = 0
  for (const entry of entries) {
    if (!entry.isFile()) continue
    const ext = path.extname(entry.name).toLowerCase()
    // Limit to typical script extensions; include .sh by default
    if (!['.sh', '.bash', '.zsh'].includes(ext)) continue
    const filePath = path.join(publicScriptsDir, entry.name)
    const content = await fs.readFile(filePath, 'utf8')
    const header = extractHeaderComments(content)
    const usage = extractPrintUsage(content)
    const base = path.basename(entry.name, ext)

    // Use print_usage content if available, otherwise fall back to header comments
    const documentation = usage || header || 'No documentation found.'

    // 1) Write simple static HTML (kept for backward-compatibility)
    const title = `${entry.name}`
    // const html = buildHtml({ title, bodyText: documentation })
    // const outHtmlPath = path.join(publicScriptsDir, `${base}.html`)
    // await fs.writeFile(outHtmlPath, html, 'utf8')

    // 2) Write a React component page
    const spec = parseUsageSpec(usage, base)
    const componentTsx = buildComponentTsx({ title, bodyText: documentation, base, spec })
    const outCompPath = path.join(srcPagesScriptsDir, `${base}.tsx`)
    await fs.writeFile(outCompPath, componentTsx, 'utf8')

    // 3) Write the Markdown page published on opensource.byjg.com
    const description = extractDescription(header, entry.name)
    const docMd = buildDocMd({ base, name: entry.name, description, documentation })
    await fs.writeFile(path.join(docsScriptsDir, `${base}.md`), docMd, 'utf8')
    docItems.push({ base, description })

    // 4) Collect route info
    routeItems.push({ base, importName: makeComponentName(base), path: `/scripts/${base}`, source: "/scripts" })

    // 5) Reuse the description without repeating the script filename.
    listItems.push({ base, description })

    count++
  }

  // Sort list items alphabetically by base
  listItems.sort((a, b) => a.base.localeCompare(b.base))

  // Docs index and sidebar category
  docItems.sort((a, b) => a.base.localeCompare(b.base))
  await fs.writeFile(path.join(docsScriptsDir, 'README.md'), buildDocIndexMd(docItems), 'utf8')
  await fs.writeFile(
    path.join(docsScriptsDir, '_category_.json'),
    JSON.stringify({ label: 'Scripts', position: 2 }, null, 2) + '\n',
    'utf8'
  )

  // Generate routes file
  const imports = routeItems
    .map(({ base, importName , source}) => `import ${importName} from ".${source}/${base}";`)
    .join('\n')

  const routesArray = `export const scriptRoutes = [\n${routeItems
    .map(({ path: p, importName }) => `  { path: "${p}", element: <${importName} /> },`)
    .join('\n')}\n];\n`

  const routesFile = `// ------------------------------------------------------------------------------------
// Auto-generated — routes for /scripts/* pages derived from public/scripts/*.sh
// ------------------------------------------------------------------------------------

${imports}

${routesArray}
`
  await fs.writeFile(path.join(srcGeneratedDir, 'scriptRoutes.tsx'), routesFile, 'utf8')

  // Generate List component with search and table (no route)
  const listRows = JSON.stringify(listItems)
  const listComponent = `// ------------------------------------------------------------------------------------
// Auto-generated — List component built from public/scripts headers. Do not edit.
// ------------------------------------------------------------------------------------

import { useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { ArrowRight, Search } from "lucide-react";

const data = ${listRows} as { base: string; description: string }[];

export default function List() {
  const [q, setQ] = useState("");
  const filtered = useMemo(() => {
    const query = q.toLowerCase().trim();
    if (!query) return data;
    return data.filter((item) => {
      return (
        item.base.toLowerCase().includes(query) ||
        item.description.toLowerCase().includes(query)
      );
    });
  }, [q]);

  return (
    <section id="packages" aria-labelledby="packages-title" className="scroll-mt-6">
      <h2 id="packages-title" className="mb-2 text-2xl font-bold">Find a package</h2>
      <p className="mb-4 text-sm text-muted-foreground">Browse all packages or search by name or description. Select one for installation instructions.</p>
      <label htmlFor="package-search" className="sr-only">Search packages</label>
      <div className="relative">
        <Search aria-hidden="true" className="pointer-events-none absolute left-4 top-4 h-5 w-5 text-muted-foreground" />
        <input
          id="package-search"
          type="search"
          placeholder="Search packages: docker, java, kubernetes…"
          value={q}
          onChange={(e) => setQ(e.target.value)}
          className="h-13 w-full rounded-lg border border-border bg-card pl-12 pr-4 text-base text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent"
          aria-controls="package-results"
        />
      </div>
      <div className="my-4 flex flex-wrap items-center justify-between gap-2 text-sm">
        <p role="status" className="text-muted-foreground">
          {q.trim() ? filtered.length + " of " + data.length + " packages" : data.length + " packages · A–Z"}
        </p>
        {q && <button type="button" onClick={() => setQ("")} className="rounded text-accent underline underline-offset-4 focus-visible:outline-2 focus-visible:outline-accent">Clear search / Show all</button>}
      </div>
      <ul id="package-results" className="divide-y divide-border border-y border-border">
        {filtered.map(({ base, description }) => (
          <li key={base}>
            <Link to={"/scripts/" + base} className="group flex items-center gap-4 rounded px-3 py-4 transition-colors hover:bg-card focus-visible:outline-2 focus-visible:outline-accent">
              <div className="grid min-w-0 flex-1 gap-1 sm:grid-cols-[10rem_1fr] sm:gap-6">
                <span className="font-mono font-medium text-accent">{base}</span>
                <span className="text-sm text-muted-foreground group-hover:text-foreground">{description}</span>
              </div>
              <ArrowRight aria-hidden="true" className="h-4 w-4 shrink-0 text-muted-foreground group-hover:text-accent" />
            </Link>
          </li>
        ))}
      </ul>
      {filtered.length === 0 && (
        <p className="py-8 text-center text-muted-foreground">No packages found. Try another name or clear the search to see all packages.</p>
      )}
    </section>
  );
}
`
  await fs.writeFile(path.join(srcGeneratedDir, 'List.tsx'), listComponent, 'utf8')

  return { count, routes: routeItems.length }
}

if (import.meta.url === url.pathToFileURL(process.argv[1]).href) {
  generate()
    .then(({ count, routes }) => {
      console.log(`[generate-script-pages] Generated ${count} Markdown doc(s) and ${routes} React route(s) from public/scripts/*`)
    })
    .catch((err) => {
      console.error('[generate-script-pages] Failed:', err)
      process.exit(1)
    })
}
