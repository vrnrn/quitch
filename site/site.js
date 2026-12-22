// A working model of Quitch: the same two shortcuts, on a pretend Mac.
const $ = (id) => document.getElementById(id)
const screen = $('screen'), stage = $('stage'), ring = $('ring'), tag = $('tag'), notch = $('notch'), query = $('query'), results = $('results')
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches
const make = (kind, look = '') => Object.assign(document.createElement(kind), { className: look })

// In Dock order. The ones with a place on the desktop are open.
const apps = [
  ['Finder', 'finder'], ['Safari', 'safari-app', 548, 78], ['Messages', 'messages-app', 74, 296], ['Mail', 'mail'], ['Maps', 'maps'],
  ['Photos', 'photos'], ['Calendar', 'calendar-app', 590, 268], ['Reminders', 'reminders'], ['Notes', 'notes-app', 318, 188],
  ['Music', 'music-app', 90, 236], ['System Settings', 'system'], ['Xcode', 'xcode-app', 46, 66],
].map(([name, look, x, y]) => ({ name, look, x, y, window: stage.querySelector(`[data-app="${name}"]`) }))
const named = (name) => apps.find((app) => app.name === name)

let order = ['Notes', 'Safari', 'Messages', 'Music', 'Xcode', 'Calendar'].map(named)  // front to back
let spots = new Map(), picked = 1, spread = false, letGo = 0, land = 0, row = 0, shown = [], touched = false

// The Apple logo is a character only Apple's own fonts have.
if (/Mac|iPhone|iPad/.test(navigator.userAgent)) $('apple').textContent = '\uF8FF'

// December 2026 starts on a Tuesday. All plans are made up.
const plans = { 3: 'Dentist', 5: 'Dinner with Ines', 8: 'Book Club', 10: 'Review', 13: 'Pottery', 16: 'Pick up keys', 18: 'Train 6:10', 19: 'Weekend trip', 22: 'Call Jonas', 25: 'Holiday', 29: 'Library' }
for (let i = -1; i < 34; i++) {
  const day = i < 1 ? 29 + i + 1 : i > 31 ? i - 31 : i, cell = make('div', i < 1 || i > 31 ? 'out' : i === 22 ? 'today' : '')
  const number = make('span')
  number.textContent = day
  cell.append(number)
  if (plans[i]) {
    const plan = make('b')
    plan.textContent = plans[i]
    cell.append(plan)
    if ([5, 18, 19].includes(i)) cell.classList.add('warm')
    if ([13, 25].includes(i)) cell.classList.add('leaf')
  }
  $('month').append(cell)
}

for (const app of apps) {
  const button = make('button', app.window ? 'runs' : '')
  button.type = 'button'
  button.tabIndex = -1
  button.setAttribute('aria-label', app.name)
  button.append(make('div', `app ${app.look}`))
  button.addEventListener('click', () => { commit(); go(app) })
  app.dock = button
  $('dock').append(button)
  if (!app.window) continue
  app.badge = make('div', `app ${app.look}`)
  $('badges').append(app.badge)
}
$('dock').append(make('hr'), make('div', 'app trash'))

function layout() {
  const width = screen.offsetWidth, height = screen.offsetHeight
  const columns = width > 1200 ? 3 : 2, rows = 6 / columns
  const cellWidth = (width - 60) / columns, cellHeight = (height - 75 - 95) / rows
  // Mission Control shrinks every window by the same amount.
  const shrink = Math.min(...order.map(({ window: w }) => Math.min((cellWidth - 44) / w.offsetWidth, (cellHeight - 34) / w.offsetHeight)))
  order.forEach((app, i) => {
    const w = app.window, scale = spread ? shrink : 1, wide = w.offsetWidth * scale, tall = w.offsetHeight * scale
    let x = Math.max(16, Math.min(app.x, width - wide - 16)), y = app.y
    if (spread) {
      x = 30 + (i % columns) * cellWidth + (cellWidth - wide) / 2
      y = 75 + Math.floor(i / columns) * cellHeight + (cellHeight - tall) / 2
      app.badge.style.transform = `translate(${x + wide / 2 - 26}px, ${y + tall - 59}px)`
    }
    w.style.transform = `translate(${x}px, ${y}px) scale(${scale})`
    w.style.zIndex = order.length - i
    w.classList.toggle('is-front', i === 0)
    spots.set(app, [x, y, wide, tall])
  })
  if (spread) drawRing()
  else $('front').textContent = order[0].name
}

function drawRing() {
  const app = order[picked], [x, y, w, h] = spots.get(app)
  ring.classList.toggle('glides', screen.classList.contains('is-landed'))
  ring.style.transform = `translate(${x - 7}px, ${y - 7}px)`
  ring.style.width = `${w + 14}px`
  ring.style.height = `${h + 14}px`
  tag.textContent = app.name
  tag.style.transform = `translate(${x + w / 2 - tag.offsetWidth / 2}px, ${y + h - 91}px)`
}

function go(app) {
  $('status').textContent = `Switched to ${app.name}`
  if (app.window) {
    order = [app, ...order.filter((other) => other !== app)]
    layout()
  } else {
    app.dock.classList.remove('bounces')
    app.dock.offsetWidth  // restarts the animation
    app.dock.classList.add('bounces')
    $('front').textContent = app.name
  }
}

// ⌘Tab. Pressing again moves on. A pause counts as letting go of ⌘.
function tab() {
  closeBar()
  clearTimeout(letGo)
  if (spread) picked = (picked + 1) % order.length
  else {
    spread = true
    picked = 1
    screen.classList.add('is-spread')
    land = setTimeout(() => screen.classList.add('is-landed'), calm ? 0 : 330)
  }
  layout()
  letGo = setTimeout(() => commit(), 1600)
}

function commit(app = order[picked]) {
  clearTimeout(letGo)
  clearTimeout(land)
  if (!spread) return
  spread = false
  screen.classList.remove('is-spread', 'is-landed')
  go(app)
}

const under = (event) => order.find((app) => app.window.contains(event.target))
stage.addEventListener('pointermove', (event) => {
  const i = order.indexOf(under(event))
  if (!spread || i < 0) return
  clearTimeout(letGo)
  if (i !== picked) { picked = i; drawRing() }
})
stage.addEventListener('click', (event) => {
  const app = under(event)
  if (app) spread ? commit(app) : go(app)
})
stage.addEventListener('pointerleave', () => { if (spread) letGo = setTimeout(() => commit(), 900) })

// ⌘Space
function openBar() {
  commit()
  notch.inert = false
  notch.classList.add('is-open')
  $('space').classList.add('is-down')
  query.value = ''
  row = 0
  list()
  query.focus({ preventScroll: true })
}

function closeBar() {
  notch.inert = true
  notch.classList.remove('is-open')
  $('space').classList.remove('is-down')
  notch.style.height = ''
}

function list() {
  const q = query.value.trim().toLowerCase()
  const all = [...order.slice(1), order[0], ...apps.filter((app) => !app.window)], lower = (app) => app.name.toLowerCase()
  shown = [...all.filter((app) => lower(app).startsWith(q)), ...all.filter((app) => q && lower(app).indexOf(q) > 0)].slice(0, 7)
  results.replaceChildren(...shown.map((app, i) => {
    const li = make('li', i === row ? 'on' : ''), hint = make('span')
    hint.textContent = app.window ? 'Switch' : 'Open'
    li.append(make('div', `app ${app.look}`), app.name, hint)
    li.addEventListener('click', () => choose(app))
    return li
  }))
  notch.style.height = `${33 + 56 + shown.length * 44 + (shown.length ? 10 : 0)}px`
}

function choose(app) {
  closeBar()
  go(app)
  $('space').focus({ preventScroll: true })
}

query.addEventListener('input', () => { row = 0; list() })
query.addEventListener('keydown', (event) => {
  const step = { ArrowDown: 1, ArrowUp: -1 }[event.key]
  if (step && shown.length) {
    event.preventDefault()
    row = (row + step + shown.length) % shown.length
    list()
  } else if (event.key === 'Enter' && shown[row]) {
    event.preventDefault()
    choose(shown[row])
  } else if (event.key === 'Escape') {
    closeBar()
    $('space').focus({ preventScroll: true })
  }
})
document.addEventListener('pointerdown', (event) => {
  touched = true
  if (!notch.contains(event.target) && !$('space').contains(event.target)) closeBar()
})
document.addEventListener('keydown', () => { touched = true })
$('space').addEventListener('click', () => (notch.inert ? openBar() : closeBar()))
$('tab').addEventListener('click', tab)

function fit() {
  screen.style.setProperty('--s', screen.parentElement.clientWidth / screen.offsetWidth)
  layout()
}
new ResizeObserver(fit).observe(screen.parentElement)
fit()
// Windows start in place. Only later moves are animated.
requestAnimationFrame(() => requestAnimationFrame(() => screen.classList.add('is-ready')))

// Shown once, when the Mac comes into view, unless the visitor gets there first.
if (!calm) {
  const seen = new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting) return
    seen.disconnect()
    const press = () => {
      if (touched) return
      $('tab').classList.add('is-down')
      setTimeout(() => $('tab').classList.remove('is-down'), 130)
      tab()
    }
    setTimeout(press, 1000)
    setTimeout(press, 2100)
    setTimeout(press, 2700)
  }, { threshold: 0.6 })
  seen.observe(screen.parentElement)
}
