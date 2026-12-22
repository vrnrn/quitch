// A small working model of Quitch: the same two shortcuts on six pretend windows.
const $ = (id) => document.getElementById(id)
const screen = $('screen'), stage = $('stage'), ring = $('ring'), notch = $('notch'), query = $('query'), results = $('results')
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches
const narrow = matchMedia('(max-width: 760px)')

// Where each window sits on the desktop, in the screen's own units.
const homes = { Browser: [45, 7], Code: [4, 6], Calendar: [51, 24], Messages: [5, 22], Music: [68, 13], Notes: [24, 17] }
let order = [...stage.children].reverse()  // front to back
let spots = new Map(), picked = 1, spread = false, letGo = 0, land = 0, row = 0, shown = []
const name = (w) => w.dataset.app

// Late December, filled in by hand.
const plans = { 2: 'Dentist', 5: 'Dinner', 11: 'Review', 16: 'Pick up keys', 19: 'Train 6:10', 20: 'Coast', 24: 'Home' }
for (let day = 1; day <= 28; day++) {
  const cell = document.createElement('div')
  cell.textContent = day
  if (day === 22) cell.className = 'today'
  if (plans[day]) {
    const plan = document.createElement('b')
    plan.textContent = plans[day]
    if (day > 18) cell.className = 'warm'
    cell.append(plan)
  }
  $('month').append(cell)
}

const unit = () => parseFloat(getComputedStyle(screen).fontSize)

function layout() {
  const em = unit(), width = screen.clientWidth / em, height = screen.clientHeight / em
  const columns = narrow.matches ? 2 : 3, rows = 6 / columns
  const cellWidth = (width - 6) / columns, cellHeight = (height - 7) / rows
  order.forEach((w, i) => {
    const wide = w.offsetWidth / em, tall = w.offsetHeight / em
    let [x, y] = homes[name(w)], scale = 1
    if (narrow.matches) { x = Math.max(2, Math.min(x * 0.6, width - wide - 2)); y *= 1.5 }
    if (spread) {
      scale = Math.min((cellWidth - 4) / wide, (cellHeight - 4) / tall)
      x = 3 + (i % columns) * cellWidth + (cellWidth - wide * scale) / 2
      y = 5 + Math.floor(i / columns) * cellHeight + (cellHeight - tall * scale) / 2
    }
    w.style.transform = `translate(${x}em, ${y}em) scale(${scale})`
    w.style.zIndex = order.length - i
    spots.set(w, [x, y, wide * scale, tall * scale])
  })
  if (spread) drawRing()
  else $('front').textContent = name(order[0])
}

function drawRing() {
  const [x, y, w, h] = spots.get(order[picked]), gap = 0.9
  ring.classList.toggle('glides', screen.classList.contains('is-landed'))
  ring.style.transform = `translate(${x - gap}em, ${y - gap}em)`
  ring.style.width = `${w + 2 * gap}em`
  ring.style.height = `${h + 2 * gap}em`
  $('name').textContent = name(order[picked])
}

function bringForward(w) {
  order = [w, ...order.filter((other) => other !== w)]
  $('status').textContent = `Switched to ${name(w)}`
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
  letGo = setTimeout(commit, 1500)
}

function commit(w = order[picked]) {
  clearTimeout(letGo)
  clearTimeout(land)
  if (!spread) return
  spread = false
  screen.classList.remove('is-spread', 'is-landed')
  bringForward(w)
  layout()
}

stage.addEventListener('pointermove', (event) => {
  const i = order.indexOf(event.target.closest('.window'))
  if (!spread || i < 0) return
  clearTimeout(letGo)
  if (i !== picked) { picked = i; drawRing() }
})
stage.addEventListener('click', (event) => {
  const w = event.target.closest('.window')
  if (!w) return
  if (spread) return commit(w)
  bringForward(w)
  layout()
})
stage.addEventListener('pointerleave', () => { if (spread) letGo = setTimeout(commit, 900) })

// ⌘Space.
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
  const all = [...order.slice(1), order[0]]
  shown = [...all.filter((w) => name(w).toLowerCase().startsWith(q)), ...all.filter((w) => q && name(w).toLowerCase().indexOf(q) > 0)]
  results.replaceChildren(...shown.map((w, i) => {
    const li = document.createElement('li'), hint = document.createElement('span')
    li.textContent = name(w)
    li.classList.toggle('on', i === row)
    hint.textContent = 'Switch'
    li.append(hint)
    li.addEventListener('click', () => choose(w))
    return li
  }))
  notch.style.height = `${7.4 + shown.length * 3.92}em`
}

function choose(w) {
  closeBar()
  bringForward(w)
  layout()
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
$('space').addEventListener('click', () => (notch.inert ? openBar() : closeBar()))
$('tab').addEventListener('click', tab)
new ResizeObserver(layout).observe(screen)
layout()
// Windows start in place. Only later moves are animated.
requestAnimationFrame(() => requestAnimationFrame(() => screen.classList.add('is-ready')))

// Shown once, when the screen comes into view, unless the visitor gets there first.
let touched = false
document.addEventListener('keydown', () => { touched = true })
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
    setTimeout(press, 900)
    setTimeout(press, 1900)
    setTimeout(press, 2500)
  }, { threshold: 0.5 })
  seen.observe(screen)
}
