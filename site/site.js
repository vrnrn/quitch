// The demo: a notch you can type into, and windows that light up when picked.
const apps = ['Notes', 'Music', 'Mail', 'Calendar', 'Maps']
const $ = (id) => document.getElementById(id)
const notch = $('notch'), panel = $('panel'), query = $('query'), results = $('results'), desk = $('desk'), open = $('open')
let shown = [], row = 0

const windows = apps.map((name) => {
  const button = document.createElement('button')
  const label = document.createElement('span')
  button.type = 'button'
  button.className = 'window'
  label.textContent = name
  button.append(label)
  for (const event of ['pointerenter', 'focus', 'click']) button.addEventListener(event, () => pick(name))
  desk.append(button)
  return button
})

function pick(name) {
  windows.forEach((w, i) => {
    w.classList.toggle('is-picked', apps[i] === name)
    w.setAttribute('aria-pressed', apps[i] === name)
  })
}

function render() {
  const q = query.value.trim().toLowerCase()
  shown = apps.filter((a) => a.toLowerCase().startsWith(q)).concat(apps.filter((a) => q && a.toLowerCase().indexOf(q) > 0))
  results.replaceChildren(...shown.map((name, i) => {
    const li = document.createElement('li')
    const button = document.createElement('button')
    button.type = 'button'
    button.tabIndex = -1
    button.textContent = name
    button.classList.toggle('is-picked', i === row)
    button.addEventListener('click', () => choose(name))
    li.append(button)
    return li
  }))
  notch.style.setProperty('--open-height', `${78 + shown.length * 44}px`)
}

function toggle(on) {
  notch.classList.toggle('is-open', on)
  open.setAttribute('aria-expanded', on)
  panel.inert = !on
  if (!on) return
  query.value = ''
  row = 0
  render()
  query.focus({ preventScroll: true })
}

function choose(name) {
  toggle(false)
  pick(name)
  $('status').textContent = `Switched to ${name}`
  open.focus({ preventScroll: true })
}

open.addEventListener('click', () => toggle(true))
query.addEventListener('input', () => { row = 0; render() })
query.addEventListener('keydown', (event) => {
  const step = { ArrowDown: 1, ArrowUp: -1 }[event.key]
  if (step && shown.length) {
    row = (row + step + shown.length) % shown.length
    render()
    event.preventDefault()
  } else if (event.key === 'Enter' && shown[row]) {
    event.preventDefault()
    choose(shown[row])
  } else if (event.key === 'Escape') {
    toggle(false)
    open.focus({ preventScroll: true })
  }
})
document.addEventListener('pointerdown', (event) => { if (!notch.contains(event.target)) toggle(false) })
notch.addEventListener('focusout', (event) => { if (event.relatedTarget && !notch.contains(event.relatedTarget)) toggle(false) })

$('copy').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText($('command').textContent)
    $('copy').textContent = 'Copied'
    $('status').textContent = 'Install command copied'
    setTimeout(() => { $('copy').textContent = 'Copy' }, 1600)
  } catch {
    getSelection().selectAllChildren($('command'))
  }
})

pick(apps[0])
