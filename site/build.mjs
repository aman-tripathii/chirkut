// Puts the site together: node build.mjs → public/
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'

const SITE = 'https://chirkut.sakama.in', REPO = 'https://github.com/aman-tripathii/chirkut'
const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8')
const out = new URL('public/', import.meta.url)
const fill = (text, values) => text.replace(/\{\{(\w+)\}\}/g, (_, key) => {
  if (!(key in values)) throw new Error(`nothing to put in {{${key}}}`)
  return values[key]
})

const posts = readdirSync(new URL('src/posts/', import.meta.url)).filter((f) => f.endsWith('.html')).map((file) => {
  const text = read(`src/posts/${file}`), [, head] = text.match(/^<!--\n([\s\S]*?)\n-->\n/)
  const facts = Object.fromEntries(head.split('\n').map((l) => [l.slice(0, l.indexOf(':')), l.slice(l.indexOf(':') + 1).trim()]))
  const day = new Date(`${facts.date}T00:00:00Z`)
  return {
    ...facts, slug: file.replace(/^\d+-|\.html$/g, ''), body: text.replace(/^<!--[\s\S]*?-->\n/, ''),
    day: day.toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }),
    order: file,
  }
}).sort((a, b) => b.order.localeCompare(a.order))

const card = (p, level = 'h3') => `<li class="post" data-kind="${p.kind}">
  <a href="/updates/${p.slug}">
    <span class="post-art">${p.art.startsWith('cast/') ? `<img class="film" src="/${p.art}.webp" alt="" width="360" height="528" loading="lazy">` : `<img src="/img/${p.art}.webp" alt="" width="480" height="480" loading="lazy">`}</span>
    <span class="post-meta"><time datetime="${p.date}">${p.day}</time><span>${p.kind}</span></span>
    <${level}>${p.title}</${level}>
    <span class="post-line">${p.line}</span>
  </a>
</li>`

const shell = read('src/shell.html')
function page(path, { title, line, body, kind = '' }) {
  const url = SITE + (path === 'index' ? '/' : `/${path}`)
  const html = fill(shell, { title, line, url, site: SITE, repo: REPO, kind, body: fill(body, { repo: REPO, latest: posts.slice(0, 3).map((p) => card(p)).join('\n') }) })
  const file = new URL(`${path}.html`, out)
  mkdirSync(new URL('.', file), { recursive: true })
  writeFileSync(file, html)
}

rmSync(out, { recursive: true, force: true })
mkdirSync(out, { recursive: true })
for (const item of ['cast', 'img', 'logos', 'icons', 'site.css', 'site.js']) cpSync(new URL(`src/${item}`, import.meta.url), new URL(item, out), { recursive: true })

page('index', { title: 'Chirkut: someone lives in your notch', line: 'A notch companion for macOS. See what your coding agents need, what is playing and what is next. Free and open source.', body: read('src/home.html'), kind: 'home' })

const kinds = [...new Set(posts.map((p) => p.kind))]
page('updates', {
  title: 'Updates: Chirkut', line: 'What changed in Chirkut, in plain words.', kind: 'inner',
  body: `<div class="wrap updates">
  <h1>What changed</h1>
  <p class="lede">New work on Chirkut, in plain words, with what has not been tried yet.</p>
  <div class="find" hidden>
    <label class="search"><span class="sr">Search updates</span><input type="search" placeholder="Search updates" autocomplete="off"></label>
    <div class="kinds" role="group" aria-label="Show"><button type="button" aria-pressed="true" data-show="">All</button>${kinds.map((k) => `<button type="button" aria-pressed="false" data-show="${k}">${k}</button>`).join('')}</div>
  </div>
  <ul class="posts">${posts.map((p) => card(p, 'h2')).join('\n')}</ul>
  <p class="none" hidden>No update matches. Try a shorter word, or choose All.</p>
</div>` })

posts.forEach((p, i) => {
  const next = posts[(i + 1) % posts.length]
  page(`updates/${p.slug}`, {
    title: `${p.title}: Chirkut`, line: p.line, kind: 'inner',
    body: `<article class="wrap article">
  <p class="back"><a href="/updates">All updates</a></p>
  <h1>${p.title}</h1>
  <p class="post-meta"><time datetime="${p.date}">${p.day}</time><span>${p.kind}</span></p>
  <div class="prose">${p.body}
  <p class="source">The code: ${p.prs.split(' ').map((n) => `<a href="${REPO}/pull/${n}">#${n}</a>`).join(', ')}</p></div>
  <p class="next"><span>Next</span><a href="/updates/${next.slug}">${next.title}</a></p>
</article>` })
})

page('404', { title: 'Not found: Chirkut', line: 'There is no page here.', kind: 'inner', body: `<div class="wrap lost"><div class="cast" data-act="shrug"></div><h1>There is no page here</h1><p class="lede"><a href="/">Go to the home page</a></p></div>` })

writeFileSync(new URL('robots.txt', out), `User-agent: *\nAllow: /\nSitemap: ${SITE}/sitemap.xml\n`)
writeFileSync(new URL('sitemap.xml', out), `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${['', 'updates', ...posts.map((p) => `updates/${p.slug}`)].map((u) => `<url><loc>${SITE}/${u}</loc></url>`).join('')}</urlset>\n`)
console.log(`built ${posts.length + 3} pages`)
