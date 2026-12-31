import type { On, PromptSubmitResult, SessionMessage } from 'claude-code'
import { type Engine, expect, mock, test } from 'claude-code/testing'

const FOLDER = '/answers'
const REPLY = 'reply-1'
const said = (role: 'user' | 'assistant', text: string, uuid = 'row'): SessionMessage => ({ role, text, uuid, toolUses: [] })

/** Stands for Claude Code: a folder in memory, one session, and what reached it as a prompt. */
async function desk($: Engine, on: On, { env = {}, isInteractive = true, status = 'idle', hasFolder = true } = {}) {
  const files = new Map<string, string>()
  const it = {
    files, hasFolder, session: 's1', status, prompts: [] as string[], uses: 0, isTakenBack: false,
    rows: [said('user', 'hello'), said('assistant', 'Shall I?', REPLY)],
    submit: async (text: string): Promise<PromptSubmitResult> => ({ text }),
    /** A hook of his own. */
    hook: async (): Promise<void> => {},
    clock: mock.clock(on, { now: 1000 }),
    names: (): string[] => [...files.keys()].map(path => path.slice(FOLDER.length + 1)).sort(),
    token: (): string | undefined => {
      const file = files.get(`${FOLDER}/${it.session}.ready.json`)
      return file === undefined ? undefined : (JSON.parse(file).token as string)
    },
    /** Puts an answer there as the app does, and says what came of it. */
    answer: async (text = 'yes', { token, reply = REPLY, until = 20_000 }: { token?: string; reply?: string; until?: number } = {}): Promise<string | undefined> => {
      const base = `${FOLDER}/${it.session}.${token ?? it.token()}.${++it.uses}`
      files.set(`${base}.answer.json`, JSON.stringify({ reply, text, until }))
      await it.clock.advance(1000)
      return it.outcome(base)
    },
    outcome: (base = ''): string | undefined => {
      const file = [...files].find(([path]) => path.startsWith(base) && path.endsWith('.result.json'))
      return file === undefined ? undefined : (JSON.parse(file[1]).outcome as string)
    },
    turn: async (reason: 'answer' | 'aborted' | 'error' = 'answer', agentId?: string): Promise<void> => {
      await $.turn.start({ text: '', turnId: 't', agentId })
      await $.turn.complete({ answer: '', durationMs: 1, isAborted: reason === 'aborted', turnId: 't', agentId, reason })
    },
  }
  mock.env(on, { HOME: '/home', OPEN_THREAD_TRACKER_ANSWERS: FOLDER, ...env })
  on('fs.exists', (_, e) => ({ value: e.path === FOLDER ? it.hasFolder : files.has(e.path) }))
  on('fs.list', () => {
    if (!it.hasFolder) return { deny: 'ENOENT' }
    return { value: it.names().map(name => ({ name, kind: 'file' as const, size: 1, mtimeMs: 0, isLink: false })) }
  })
  on('fs.read', (_, e) => ({ value: files.get(e.path) ?? '' }))
  on('fs.write', (_, e) => {
    files.set(e.path, e.text)
    return { value: undefined }
  })
  on('fs.remove', (_, e) => {
    if (!files.delete(e.path)) return { deny: 'ENOENT' }
    return { value: undefined }
  })
  on('fs.rename', (_, e) => {
    const file = files.get(e.from)
    if (file === undefined || it.isTakenBack) return { deny: 'ENOENT' }
    files.delete(e.from)
    files.set(e.to, file)
    return { value: undefined }
  })
  on('session.id', () => ({ value: it.session }))
  on('session.info', () => ({ value: { transcriptPath: '', state: { status: it.status as 'idle' } } }))
  on('session.messages', (_, e) => ({ value: it.rows.slice(-(e.last ?? 100)) }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  // The kit takes no other answer here. What a real `/clear` and `/resume` do was tried in Claude Code itself.
  on('session.load', () => ({ skip: 'no' }))
  on('session.end', (_, e) => ({ sessionId: e.sessionId }))
  on('turn.start', (_, e) => ({ turnId: e.turnId }))
  on('turn.complete', () => ({ text: '' }))
  on('classic.UserPromptSubmit', async () => {
    await it.hook()
    return {}
  })
  on('prompt.submit', async (_, e) => {
    it.prompts.push(e.text)
    return it.submit(e.text)
  })
  await $.session.start({ cwd: '/', surface: isInteractive ? 'terminal' : null, isInteractive })
  await it.clock.settle()
  return it
}

test('an answer goes in as his words, once', async ($, on) => {
  const it = await desk($, on)
  const token = it.token()
  expect(await it.answer('yes')).toBe('sent')
  expect(it.prompts).toEqual(['yes'])
  expect(it.names().filter(name => !name.endsWith('.result.json'))).toEqual([])
  await it.answer('again', { token })
  await it.turn()
  await it.answer('later', { token })
  expect(it.prompts).toEqual(['yes'])
  expect(await it.answer('next')).toBe('sent')
})

test('nothing happens in Orca', async ($, on) => {
  const it = await desk($, on, { env: { TERM_PROGRAM: 'Orca' } })
  await it.turn()
  await it.clock.advance(2000)
  expect(it.names()).toEqual([])
})

test('nothing happens where nobody is at the prompt', async ($, on) => {
  const it = await desk($, on, { isInteractive: false })
  await it.turn()
  await it.clock.advance(2000)
  expect(it.names()).toEqual([])
})

test('the folder can come later, and the plugin never makes it', async ($, on) => {
  const it = await desk($, on, { hasFolder: false })
  await it.turn()
  await it.clock.advance(2000)
  expect(it.names()).toEqual([])
  it.hasFolder = true
  await it.clock.advance(1000)
  expect(it.token()).toBeDefined()
})

test('a ready file that went away comes back with the same token', async ($, on) => {
  const it = await desk($, on)
  const token = it.token()
  it.files.clear()
  await it.clock.advance(1000)
  expect(it.token()).toBe(token)
})

test('only an answered turn of the session itself opens it', async ($, on) => {
  const it = await desk($, on)
  const token = it.token()
  await it.turn('answer', 'agent')
  expect(it.token()).toBe(token)
  await $.turn.start({ text: '', turnId: 't' })
  expect(it.token()).toBeUndefined()
  await it.turn('aborted')
  await it.turn('error')
  expect(it.token()).toBeUndefined()
  await it.turn()
  expect(it.token()).toBeDefined()
  expect(it.token()).not.toBe(token)
})

test('a reload in the middle of a turn opens nothing', async ($, on) => {
  const it = await desk($, on, { status: 'busy' })
  await it.clock.advance(1000)
  expect(it.token()).toBeUndefined()
})

test('at a menu, while an agent runs, and for another reply it refuses, and takes a new answer after', async ($, on) => {
  const it = await desk($, on)
  for (const status of ['waiting', 'busy']) {
    it.status = status
    expect(await it.answer()).toBe('refused')
  }
  it.status = 'idle'
  expect(await it.answer('yes', { reply: 'another' })).toBe('refused')
  expect(await it.answer('/clear')).toBe('refused')
  it.rows.push(said('user', 'typed in another window'))
  expect(await it.answer()).toBe('refused')
  expect(it.prompts).toEqual([])
  it.rows.pop()
  it.rows.push(said('user', '<command-name>/model</command-name>'), said('user', '<local-command-stdout>ok</local-command-stdout>'))
  expect(await it.answer()).toBe('sent')
})

test('an old answer is thrown away', async ($, on) => {
  const it = await desk($, on)
  expect(await it.answer('yes', { until: 900 })).toBeUndefined()
  expect(it.names()).toEqual(['s1.ready.json'])
  expect(it.prompts).toEqual([])
})

test('an answer the app took back first leaves nothing', async ($, on) => {
  const it = await desk($, on)
  it.isTakenBack = true
  const token = it.token()
  expect(await it.answer()).toBeUndefined()
  expect(it.prompts).toEqual([])
  expect(it.token()).not.toBe(token)
})

test('only a refusal by Claude Code counts as not sent', async ($, on) => {
  const it = await desk($, on)
  it.submit = async () => ({ drop: 'no' })
  expect(await it.answer()).toBe('refused')
  expect(it.token()).toBeDefined()
  it.files.clear()
  it.submit = async () => {
    throw new Error('something with his words in it')
  }
  await it.clock.advance(1000)
  expect(await it.answer()).toBe('unknown')
  expect(it.token()).toBeUndefined()
  expect([...it.files.values()].join()).not.toMatch(/his words/)
})

test('a prompt Claude Code lets in late is stopped at the door, and his own is not', async ($, on) => {
  const it = await desk($, on)
  let letIn: (result: PromptSubmitResult) => void = () => {}
  it.submit = () => new Promise(resolve => (letIn = resolve))
  await it.answer('yes', { until: 4000 })
  expect(it.prompts).toEqual(['yes'])
  expect(it.outcome()).toBeUndefined()
  expect(await $.classic.UserPromptSubmit({ prompt: 'yes' })).toEqual({})
  expect(await $.classic.UserPromptSubmit({ prompt: 'something else' })).toEqual({})
  await it.clock.advance(4000)
  expect((await $.classic.UserPromptSubmit({ prompt: 'yes' })).block).toMatch(/too late/)
  expect(await $.classic.UserPromptSubmit({ prompt: 'something else' })).toEqual({})
  letIn({ drop: 'too late' })
  await it.clock.settle()
  expect(it.outcome()).toBe('refused')
  expect(await $.classic.UserPromptSubmit({ prompt: 'yes' })).toEqual({})
})

test('an answer that gets late in a slow hook of his is stopped too', async ($, on) => {
  const it = await desk($, on)
  it.submit = () => new Promise(() => {})
  await it.answer('yes', { until: 4000 })
  it.hook = () => it.clock.advance(4000)
  expect((await $.classic.UserPromptSubmit({ prompt: 'yes' })).block).toMatch(/too late/)
})

test('his own turn ends an answer that still waits', async ($, on) => {
  const it = await desk($, on)
  it.submit = () => new Promise(() => {})
  await it.answer()
  await $.turn.start({ text: 'his', turnId: 't' })
  expect((await $.classic.UserPromptSubmit({ prompt: 'yes' })).block).toMatch(/too late/)
})

test('a /clear or /resume ends an answer that still waits, before it starts', async ($, on) => {
  const it = await desk($, on)
  it.submit = () => new Promise(() => {})
  await it.answer()
  await $.session.load({ messages: [] })
  expect((await $.classic.UserPromptSubmit({ prompt: 'yes' })).block).toMatch(/too late/)
  expect(it.token()).toBeUndefined()
})

test('a swap that was called off leaves the session open', async ($, on) => {
  const it = await desk($, on)
  const token = it.token()
  await $.session.load({ id: 's3' })
  expect(it.token()).toBeDefined()
  expect(it.token()).not.toBe(token)
})

test('the same words typed by him go in while ours is stopped', async ($, on) => {
  const it = await desk($, on)
  it.submit = () => new Promise(() => {})
  await it.answer('yes', { until: 2000 })
  await it.clock.advance(4000)
  let isStopped = true
  it.submit = async text => {
    isStopped = (await $.classic.UserPromptSubmit({ prompt: text })).block !== undefined
    return { text }
  }
  await $.prompt.submit({ text: 'yes', wait: false, origin: { kind: 'composer' } })
  expect(isStopped).toBe(false)
})

test('the end of the session takes its file away', async ($, on) => {
  const it = await desk($, on)
  await $.session.end({ reason: 'prompt_input_exit', sessionId: 's1', resume: {} as never })
  await it.clock.advance(1000)
  expect(it.names()).toEqual([])
})
