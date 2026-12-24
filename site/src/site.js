// The notch, the character and a few small things. No libraries, nothing loaded from other hosts.
const $ = (q, r = document) => r.querySelector(q), $$ = (q, r = document) => [...r.querySelectorAll(q)]
const still = matchMedia('(prefers-reduced-motion: reduce)')

// MARK: The character

/// Shows one act. Each act is its own film, made the first time it is wanted and kept after that.
function act(stage, name) {
  if (!stage || stage.dataset.now === name) return
  stage.dataset.now = name
  let film = $(`[data-film="${name}"]`, stage)
  if (!film) {
    if (still.matches) {
      film = new Image()
      film.src = `/cast/${name}.webp`
    } else {
      film = document.createElement('video')
      Object.assign(film, { muted: true, loop: true, playsInline: true, preload: 'auto' })
      film.disableRemotePlayback = true
      for (const [end, type] of [['mov', 'video/quicktime; codecs="hvc1"'], ['webm', 'video/webm; codecs="vp9"']]) {
        const source = document.createElement('source')
        Object.assign(source, { src: `/cast/${name}.${end}`, type })
        film.append(source)
      }
    }
    film.dataset.film = name
    if (film instanceof Image) film.alt = ''
    else film.setAttribute('aria-hidden', 'true')
    stage.append(film)
  }
  const swap = () => {
    if (stage.dataset.now !== name) return
    for (const other of stage.children) { other.classList.toggle('on', other === film); if (other !== film) other.pause?.() }
    if (film.play && stage.dataset.seen) { film.currentTime = 0; film.play().catch(() => {}) }
  }
  // The old film stays until the new one has a picture, so the character never blinks out.
  if (film instanceof Image || film.readyState >= 2) swap()
  else film.addEventListener('loadeddata', swap, { once: true })
}

const seen = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) {
    if (isIntersecting) {
      target.dataset.seen = '1'
      if (!target.dataset.now) act(target, target.dataset.act)
      $('.on', target)?.play?.().catch(() => {})
    } else {
      delete target.dataset.seen
      for (const film of target.children) film.pause?.()
    }
  }
}, { rootMargin: '120px' })
$$('.cast').forEach((c) => seen.observe(c))

// MARK: The notch

const notch = $('.notch'), island = $('.island'), wings = $('.wings'), hero = $('.hero'), lead = $('#hero-cast')
const icon = (path) => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${path}"/></svg>`
const PLAY = 'M7 4.8v14.4a1 1 0 0 0 1.5.86l12-7.2a1 1 0 0 0 0-1.72l-12-7.2A1 1 0 0 0 7 4.8Z', PAUSE = 'M6 4h4v16H6zM14 4h4v16h-4z'
const BACK = 'M11 6v12L2.5 12zM21 6v12l-8.5-6z', NEXT = 'M13 6v12l8.5-6zM3 6v12l8.5-6z'
const eq = '<span class="eq"><i></i><i></i><i></i><i></i></span>', sleeve = '<span class="sleeve"></span>'

/// w and h on a wide screen, and h on a phone, where the notch is as wide as the screen allows.
const scenes = {
  needs: { w: 620, h: 158, tall: 178, act: 'needs', html: `<img class="face" src="/img/guarding.webp" alt=""><div class="what"><b>storefront needs you</b><code>npm test</code></div><div class="pair"><button type="button" data-do="deny">Deny</button><button type="button" class="on" data-do="allow">Allow</button></div>` },
  working: { w: 480, h: 132, tall: 132, act: 'work', html: `<span class="dot work"></span><div class="what"><b>Working</b><span>Running npm test</span></div>` },
  done: { w: 620, h: 158, tall: 158, act: 'cheer', html: `<img class="face" src="/img/saluting.webp" alt=""><div class="what"><b>Claude finished</b><span>All 42 tests pass. The cart total now rounds correctly.</span></div><span class="tick"></span>` },
  denied: { w: 480, h: 132, tall: 132, act: 'shrug', html: `<span class="dot wait"></span><div class="what"><b>Denied</b><span>Claude will not run the command.</span></div>` },
  music: { w: 560, h: 166, tall: 176, act: 'dance', html: `${sleeve}<div class="what"><b>Half Asleep, Half Home</b><span>The Night Platform</span><div class="track"><i></i></div></div><div class="keys"><button type="button" aria-label="Previous">${icon(BACK)}</button><button type="button" aria-label="Pause" data-do="pause">${icon(PAUSE)}</button><button type="button" aria-label="Next">${icon(NEXT)}</button></div>` },
  home: { w: 700, h: 168, tall: 208, act: 'coffee', html: `<div class="widgets"><div><span>Playing</span><b class="small">Half Asleep, Half Home</b></div><div><span>CPU</span><b>11%</b></div><div><span>Focus</span><b class="timer">24:59</b></div><div><span>Bengaluru</span><b>29°</b></div></div>` },
  meeting: { w: 580, h: 150, tall: 178, act: 'read', html: `<div class="what"><b>Design review in 5 minutes</b><span>11:30 to 12:00, video call</span></div><div class="pair"><button type="button" data-do="later">Not now</button><button type="button" class="on" data-do="join">Join</button></div>` },
}
const closed = {
  agents: ['<img src="/logos/claude.svg" alt="">', '<span class="dot wait"></span>1 waiting', 'needs'],
  music: [sleeve, eq, 'music'],
  home: ['<img class="inv" src="/icons/general.svg" alt="">', '<span class="timer">24:59</span>', 'home'],
  character: ['<img class="inv" src="/icons/mark.svg" alt="">', 'Out for a walk', 'home'],
  privacy: ['<img class="inv" src="/icons/lock.svg" alt="">', 'On this Mac', 'home'],
  get: ['<img class="inv" src="/icons/agents.svg" alt="">', '<span class="dot work"></span>Building', 'done'],
  updates: ['<img src="/logos/claude.svg" alt="">', '<span class="dot"></span>Finished', 'done'],
}
let scene = '', wing = '', timer = 0, touched = false

const size = (w, h, r) => { notch.style.setProperty('--w', `${w}px`); notch.style.setProperty('--h', `${h}px`); notch.style.setProperty('--r', `${r}px`) }

function show(name) {
  const s = scenes[name], phone = innerWidth <= 680, w = Math.min(s.w, innerWidth - 32), h = phone ? s.tall : s.h
  size(w, h, 26)
  notch.style.setProperty('--sw', `${w}px`)
  notch.dataset.size = 'open'
  wings.setAttribute('aria-expanded', 'true')
  if (scene !== name) island.innerHTML = `<div class="scene">${s.html}</div>`
  scene = name
  act(lead, s.act)
  const tab = { working: 'needs', denied: 'needs' }[name] ?? name
  $$('.scenes button').forEach((b) => b.setAttribute('aria-pressed', b.dataset.go === tab))
}

function close(name = wing || 'updates') {
  clearTimeout(timer)
  const [left, right] = closed[name]
  if (wing !== name || !$('.wing-l').innerHTML) { $('.wing-l').innerHTML = left; $('.wing-r').innerHTML = right }
  wing = name
  scene = ''
  notch.dataset.size = 'closed'
  wings.setAttribute('aria-expanded', 'false')
  size(innerWidth <= 680 ? 176 : 250, 36, 12)
}

const inHero = () => hero && scrollY < 90
const after = (seconds, next) => { clearTimeout(timer); timer = setTimeout(next, seconds * 1000) }

/// Plays the scenes in turn until somebody touches the notch or its buttons.
const order = ['needs', 'working', 'done', 'music', 'home', 'meeting']
function tour(i = 0) {
  if (touched || !inHero()) return
  show(order[i])
  if (!still.matches) after(order[i] === 'working' ? 3.5 : 6.5, () => tour((i + 1) % order.length))
}

island.addEventListener('click', (e) => {
  const button = e.target.closest('button')
  if (!button) return
  touched = true
  switch (button.dataset.do) {
    case 'allow': show('working'); after(3.2, () => { show('done'); if (!inHero()) after(4, () => close()) }); break
    case 'deny': show('denied'); if (!inHero()) after(3, () => close()); break
    case 'pause': {
      const paused = button.getAttribute('aria-label') === 'Play'
      button.setAttribute('aria-label', paused ? 'Pause' : 'Play')
      button.innerHTML = icon(paused ? PAUSE : PLAY)
      $('.track i').style.animationPlayState = paused ? 'running' : 'paused'
      act(lead, paused ? 'dance' : 'rest')
      break
    }
    case 'join': case 'later': if (inHero()) show('home'); else close()
  }
  // The pressed button may be gone; keep the keyboard in the notch.
  if (!button.isConnected) { notch.tabIndex = -1; notch.focus({ preventScroll: true }) }
})
$$('.scenes button').forEach((b) => b.addEventListener('click', () => { touched = true; clearTimeout(timer); show(b.dataset.go) }))
wings.addEventListener('click', () => { touched = true; show(closed[wing][2]) })
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !inHero()) close() })
document.addEventListener('click', (e) => { if (!notch.contains(e.target) && notch.dataset.size === 'open' && !inHero()) close() })

// Below the hero the notch closes and says what the part you are reading is about.
const parts = $$('[data-wing]')
let was = null
function follow() {
  const top = inHero()
  if (top) { if (was !== true) { if (touched) show('needs'); else tour() } }
  else {
    const here = parts.findLast((p) => p.getBoundingClientRect().top < innerHeight * .5)?.dataset.wing ?? (hero ? 'agents' : 'updates')
    if (was !== false || (here !== wing && notch.dataset.size === 'closed')) close(here)
    else if (here !== wing) close(here)
  }
  was = top
}
let waiting = false
addEventListener('scroll', () => { if (!waiting) { waiting = true; requestAnimationFrame(() => { waiting = false; follow() }) } }, { passive: true })
addEventListener('resize', () => { if (notch.dataset.size === 'open' && scene) show(scene); else close() })
document.addEventListener('visibilitychange', () => { if (document.hidden) clearTimeout(timer); else if (!touched && inHero()) tour(Math.max(0, order.indexOf(scene))) })
follow()

// MARK: Small things

const moods = $$('.moods button')
moods.forEach((b) => b.addEventListener('click', () => { moods.forEach((o) => o.setAttribute('aria-pressed', o === b)); act($('#paper-cast'), b.dataset.mood) }))

if (!still.matches) {
  const end = Date.now() + 25 * 60e3
  setInterval(() => {
    const s = Math.max(0, Math.round((end - Date.now()) / 1000)), text = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
    $$('.timer').forEach((t) => { t.textContent = text })
  }, 1000)
}

// Lyrics: each word fills as it is sung.
const song = $('.lyrics')
if (song) {
  const lines = $$('p', song)
  lines.forEach((p) => { p.innerHTML = p.textContent.split(' ').map((w) => `<span>${w} </span>`).join('') })
  if (still.matches) lines[1].className = 'now sung'
  else {
    let line = -1, timeout = 0
    const sing = () => {
      line = (line + 1) % lines.length
      lines.forEach((p, i) => { p.className = i === line ? 'now' : ''; $$('span', p).forEach((s) => { s.style.transition = '' }) })
      const words = $$('span', lines[line])
      let at = 250
      words.forEach((s) => { const d = 170 + s.textContent.length * 42; s.style.transition = `background-position ${d}ms linear ${at}ms`; at += d })
      void song.offsetWidth
      lines[line].classList.add('sung')
      timeout = setTimeout(sing, at + 700)
    }
    new IntersectionObserver(([e]) => { clearTimeout(timeout); if (e.isIntersecting) sing() }).observe(song)
  }
}

const tabs = $$('.code [role="tab"]'), copy = $('.copy')
const pick = (tab) => tabs.forEach((t) => { const on = t === tab; t.setAttribute('aria-selected', on); t.tabIndex = on ? 0 : -1; $(`#${t.getAttribute('aria-controls')}`).hidden = !on })
tabs.forEach((t, i) => {
  t.addEventListener('click', () => pick(t))
  t.addEventListener('keydown', (e) => { if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') { const to = tabs[(i + 1) % tabs.length]; pick(to); to.focus() } })
})
if (copy && navigator.clipboard) {
  copy.hidden = false
  copy.addEventListener('click', async () => {
    try { await navigator.clipboard.writeText($('.code pre:not([hidden])').textContent.trim()); copy.textContent = 'Copied' } catch { copy.textContent = 'Press ⌘C' }
    setTimeout(() => { copy.textContent = 'Copy' }, 1800)
  })
}

const find = $('.find')
if (find) {
  find.hidden = false
  const field = $('input', find), kinds = $$('.kinds button'), posts = $$('.post')
  let kind = ''
  const filter = () => {
    const words = field.value.toLowerCase().split(/\s+/).filter(Boolean)
    let shown = 0
    posts.forEach((p) => { const text = p.textContent.toLowerCase(), on = (!kind || p.dataset.kind === kind) && words.every((w) => text.includes(w)); p.hidden = !on; shown += on })
    $('.none').hidden = shown > 0
  }
  field.addEventListener('input', filter)
  kinds.forEach((b) => b.addEventListener('click', () => { kind = b.dataset.show; kinds.forEach((o) => o.setAttribute('aria-pressed', o === b)); filter() }))
}
$$('.menu a').forEach((a) => a.addEventListener('click', () => { $('.menu').open = false }))
