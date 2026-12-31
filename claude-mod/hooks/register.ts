import type { EngineInterface, Register, SessionMessage } from 'claude-code'

// Files in the app's private folder. `Sources/TrackerCore/ModRoute.swift` is the other end.
//   <session>.ready.json                 { token } from here: he can answer now
//   <session>.<token>.<id>.answer.json   an Answer from the app, put there with a rename
//   <session>.<token>.<id>.taken.json    the same once it is claimed. The app can't take it back then.
//   <session>.<token>.<id>.result.json   { outcome } from here
type Answer = { reply: string; text: string; until: number }
/** `unknown` when it may have been sent all the same. */
type Outcome = 'sent' | 'refused' | 'unknown'

let folder = ''
/** One for each time he can answer, and for one answer only. Null while Claude works, and after Esc or an error. */
let token: string | null = null
/** The answer that is claimed. Null as soon as the moment it was meant for is over. */
let held: Answer | null = null
/** The answer Claude Code has and hasn't let in yet. */
let sending: Answer | null = null
/** How many prompts from anyone else are on their way in. */
let others = 0

function end() {
  token = null
  held = null
}

async function hide($: EngineInterface, session: string) {
  // It may never have been there.
  await $.fs.remove(`${folder}/${session}.ready.json`).catch(() => {})
}

async function show($: EngineInterface, session: string) {
  const shown = token
  // A write would make the folder, and it is the app's to make private.
  if (shown === null || !(await $.fs.exists(folder))) return
  await $.fs.write(`${folder}/${session}.ready.json`, JSON.stringify({ token: shown }))
  if (token !== shown) await hide($, session)
}

async function open($: EngineInterface) {
  held = null
  token = crypto.randomUUID()
  await show($, await $.session.id())
}

async function look($: EngineInterface) {
  if (token === null) return
  const session = await $.session.id()
  const names = (await $.fs.list(folder)).map(file => file.name)
  if (!names.includes(`${session}.ready.json`)) await show($, session)
  const mine = `${session}.${token}.`
  const name = names.find(name => name.startsWith(mine) && name.endsWith('.answer.json'))
  if (name === undefined) return

  const file = `${folder}/${name}`
  const answer = JSON.parse(await $.fs.read(file)) as Answer
  // Left by an app that quit before it could take it back.
  if ((await $.clock.now()) > answer.until) return $.fs.remove(file)
  if (mine !== `${session}.${token}.`) return
  token = null
  held = answer
  const taken = file.replace('.answer.', '.taken.')
  // The rename fails when the app took it back first.
  const outcome = await $.fs.rename(file, taken).then(() => deliver($, answer, taken), () => null)
  if (held === answer && (outcome === null || outcome === 'refused')) await open($)
  if (outcome !== null) await $.fs.write(file.replace('.answer.', '.result.'), JSON.stringify({ outcome }))
}

/** `/model` and its like leave rows behind, and nobody said anything. The app sees to a command that holds words of his. */
function isCommand(row: SessionMessage) {
  return row.role === 'user' && /^\s*<(command-(name|message)|local-command-\w+)>/.test(row.text)
}

async function deliver($: EngineInterface, answer: Answer, taken: string): Promise<Outcome> {
  try {
    await $.fs.remove(taken)
    const rows = await $.session.messages({ last: 20 })
    const last = 'deny' in rows ? undefined : rows.findLast(row => !isCommand(row))
    if (last?.role !== 'assistant' || last.uuid !== answer.reply) return 'refused'
    const now = await $.clock.now()
    const { state } = await $.session.info()
    if (now > answer.until || state?.status !== 'idle') return 'refused'
  } catch {
    return 'refused'
  }
  // Claude Code takes no command this way, and its error for that looks like any other.
  // Without an `await` before the submit, so nothing can come between.
  if (held !== answer || answer.text.startsWith('/')) return 'refused'
  sending = answer
  try {
    const submitted = $.prompt.submit({ text: answer.text, asUser: true })
    void $.session.id().then(session => hide($, session))
    return (await submitted).drop === undefined ? 'sent' : 'refused'
  } catch {
    return 'unknown'
  } finally {
    sending = null
  }
}

/** Whether this prompt is ours. Its event doesn't say who sent it. */
function isOurs(prompt: string) {
  return sending !== null && others === 0 && prompt.trim() === sending.text.trim()
}

const late = { block: 'This answer from Thread Tracker came too late, so it was not sent.' }

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    // `claude -p` and the SDK have nobody at the prompt, and Orca has a way of its own.
    if (e.isInteractive && (await $.env.get('TERM_PROGRAM')) !== 'Orca') {
      const home = await $.env.get('HOME')
      folder = (await $.env.get('OPEN_THREAD_TRACKER_ANSWERS')) ?? `${home}/Library/Application Support/open-thread-tracker/answers`
      const { state } = await $.session.info()
      // After a reload Claude can be in the middle of a turn.
      if (state === undefined || state.status === 'idle') await open($)
      $.clock.every(1000, () => void look($).catch(() => {}))
    }
    return next(e)
  })

  // Claude Code leaves out this hook for our own prompts, and only for those.
  on('prompt.submit', async ($, e, next) => {
    others += 1
    try {
      return await next(e)
    } finally {
      others -= 1
    }
  })

  // When a menu opens or he presses Enter just before the submit, Claude Code keeps our prompt for later. This runs when it lets it in.
  on('classic.UserPromptSubmit', async ($, e, next) => {
    if (!isOurs(e.prompt)) return next(e)
    const isInTime = async () => {
      const now = await $.clock.now()
      return held !== null && held === sending && now <= held.until
    }
    if (!(await isInTime())) return late
    // His own hooks run in there, and one of them can be slow.
    const result = await next(e)
    return (await isInTime()) ? result : late
  }).catch(($, e, next) => (next.called || !isOurs(e.prompt) ? next(e) : late))

  on('turn.start', async ($, e, next) => {
    if (folder !== '' && e.agentId === undefined) {
      end()
      await hide($, await $.session.id())
    }
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const result = await next(e)
    if (folder !== '' && e.agentId === undefined && e.reason === 'answer') await open($)
    return result
  })

  on('session.load', async ($, e, next) => {
    if (folder === '') return next(e)
    const wasOpen = token !== null
    end()
    await hide($, await $.session.id())
    const loaded = await next(e)
    if (loaded.skip === undefined ? e.messages === undefined : wasOpen) await open($)
    return loaded
  })

  on('session.end', async ($, e, next) => {
    if (folder !== '') {
      // After those two it goes on with another conversation, and `session.load` has seen to that.
      if (e.reason !== 'clear' && e.reason !== 'resume') end()
      await hide($, e.sessionId)
    }
    return next(e)
  })
}
