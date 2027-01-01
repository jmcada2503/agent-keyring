/// Runs inside the page, but in an isolated world: it sees the same fields, while scripts of the page can neither see nor change it.
///
/// `enter` does everything that matters in one go: check the site, find the fields, type, check again, submit. Typing with
/// execCommand('insertText') causes the same trusted input events as a keyboard, and it is tied to this document. The
/// protocol's Input.insertText is not: it types into whatever has the focus when it arrives, which may be another page by then.
enum PageScript {
    static let source = #"""
        globalThis.K ??= (() => {
          // The fields that were typed into, the last submit event, and whether this script stopped it.
          let typed = []
          let submitted = null
          let blocked = false
          let sent = false
          // Messages that the page already showed before the form was sent.
          let oldMessages = new Set()
          // When the tool last asked something.
          let heard = performance.now()

          // ---- Finding the fields

          const isHere = origin => self === top && location.origin === origin && location.href.startsWith(origin + '/')
          const isShown = e => e.isConnected && e.getClientRects().length > 0 && getComputedStyle(e).visibility !== 'hidden'
          const isUsable = e => isShown(e) && !e.disabled && !e.readOnly
          // Not e.getAttribute: a form field with that name would replace it.
          const attribute = (e, name) => Element.prototype.getAttribute.call(e, name)
          const isMarked = (e, word) => (attribute(e, 'autocomplete') ?? '').toLowerCase().split(/\s+/).includes(word)
          const isPassword = e => e.type === 'password' && !isMarked(e, 'one-time-code') && !isMarked(e, 'new-password')
          const isText = e => ['text', 'email', 'tel'].includes(e.type)

          const inputs = (selector, test) => {
            try {
              return [...document.querySelectorAll(selector)].filter(e => e instanceof HTMLInputElement && test(e))
            } catch {
              return []  // not a valid selector
            }
          }
          const passwordFields = test => {
            const all = inputs('input', e => isPassword(e) && test(e))
            const current = all.filter(e => isMarked(e, 'current-password'))
            return current.length === 1 ? current : all
          }
          const codeFields = (selector, test) => {
            if (!selector) return inputs('input', e => isMarked(e, 'one-time-code') && test(e))
            const types = ['text', 'tel', 'number', 'password']
            return inputs(selector, e => types.includes(e.type) && !isPassword(e) && test(e))
          }
          const usernameFields = password => {
            const all = inputs('input', e => isText(e) && isUsable(e) && e.form === password.form)
            const marked = all.filter(e => isMarked(e, 'username') || isMarked(e, 'email'))
            if (marked.length) return marked
            const before = all.filter(e => e.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING)
            return before.slice(-1)
          }
          const submitButton = field => [...field.form?.elements ?? []].find(e => e.type === 'submit' && isShown(e))

          // ---- Stopping forms that would leak

          const destination = (form, button) => {
            const address = (button && attribute(button, 'formaction')) ?? attribute(form, 'action')
            try { return new URL(address || location.href, document.baseURI) } catch { return null }
          }
          // Would the browser itself put the fields in the address, or send them to another site?
          const wouldLeak = (form, button) => {
            const method = ((button && attribute(button, 'formmethod')) ?? attribute(form, 'method') ?? 'get').toLowerCase()
            if (method === 'dialog') return false
            return method !== 'post' || destination(form, button)?.origin !== location.origin
          }
          addEventListener('submit', event => { submitted = event }, true)
          // Runs after the page's own handlers. If none of them took over, the browser is about to send the form.
          addEventListener('submit', event => {
            if (event.defaultPrevented || !typed.length || !wouldLeak(event.target, event.submitter)) return
            event.preventDefault()
            blocked = true
          })

          // ---- Typing and clearing

          const type = ({ field, text, test }) => {
            field.focus()
            if (document.activeElement !== field || !isUsable(field) || !test(field)) return false
            field.select()
            return document.execCommand('insertText', false, text) && field.value === text
          }
          const clearField = field => {
            if (field.value === '') return
            field.focus()
            if (document.activeElement === field) {
              field.select()
              document.execCommand('delete')
            }
            if (field.value === '') return
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, '')
            field.dispatchEvent(new Event('input', { bubbles: true }))
          }
          const clear = () => {
            typed.forEach(clearField)
            typed = []
          }
          // If the tool stops in the middle, for example because the screen was locked, the fields are cleared from here.
          setInterval(() => { if (typed.length && performance.now() - heard > 2000) clear() }, 500)

          // ---- Messages on the page, to notice a refusal. Their text never leaves this script.

          const messages = () => {
            const places = '[role=alert],[role=status],[aria-live=assertive],[aria-live=polite]'
            const shown = [...document.querySelectorAll(places)].filter(isShown)
            return new Set(shown.map(e => e.textContent.trim()).filter(Boolean))
          }
          const rememberMessages = () => {
            oldMessages = messages()
            // A message that went away and comes back is a new one.
            const forget = () => {
              const now = messages()
              for (const text of oldMessages) if (!now.has(text)) oldMessages.delete(text)
            }
            const everything = { subtree: true, childList: true, characterData: true, attributes: true }
            new MutationObserver(forget).observe(document, everything)
          }

          // ---- The two things that the tool calls

          // Gives the page a moment. Timers are slowed down in background tabs; messages are not.
          const moment = () => new Promise(done => {
            const channel = new MessageChannel()
            channel.port1.onmessage = () => {
              channel.port1.close()
              done()
            }
            channel.port2.postMessage(0)
          })

          // What to type where. A text instead of a list says why that is not possible.
          const plan = (kind, username, secret, codeSelector) => {
            const isLogin = kind === 'password'
            const fields = isLogin ? passwordFields(isUsable) : codeFields(codeSelector, isUsable)
            if (fields.length === 0) return 'no_form'
            if (fields.length > 1 || !submitButton(fields[0])) return 'ambiguous_form'
            const secretStep = { field: fields[0], text: secret, test: isLogin ? isPassword : e => !isPassword(e) }
            if (!isLogin) return [secretStep]
            const names = usernameFields(fields[0])
            if (names.length !== 1) return 'ambiguous_form'
            return [{ field: names[0], text: username, test: isText }, secretStep]
          }

          // Waits until the page accepts the form, and presses its button. Returns a problem, or nothing.
          const submit = async (origin, steps) => {
            const { field } = steps.at(-1)
            const end = performance.now() + 1500
            while (performance.now() < end) {
              await moment()
              if (submitted) return  // some pages submit a complete code by themselves
              if (!isHere(origin) || steps.some(s => !s.field.isConnected || !s.test(s.field))) return 'page_changed'
              if (steps.some(s => s.field.value !== s.text)) return 'page_refused_input'
              const button = submitButton(field)
              if (button && !button.disabled && field.form.checkValidity()) return button.click()
            }
            return 'page_refused_input'
          }

          const typeAndSubmit = async (origin, steps) => {
            heard = performance.now()
            submitted = null
            blocked = false
            sent = false
            typed = steps.map(s => s.field)
            rememberMessages()
            if (!steps.every(type)) return isHere(origin) ? 'page_refused_input' : 'page_changed'
            const problem = await submit(origin, steps)
            if (problem) return problem
            // The page can hide the event from the guard above, so look at it again.
            if (submitted && !submitted.defaultPrevented && wouldLeak(submitted.target, submitted.submitter)) blocked = true
            if (blocked) {
              window.stop()
              return 'unsafe_form'
            }
            sent = true
            return 'sent'
          }

          const enter = async (origin, kind, username, secret, codeSelector) => {
            if (!isHere(origin)) return 'wrong_site'
            const steps = plan(kind, username, secret, codeSelector)
            if (typeof steps === 'string') return steps
            const { field } = steps.at(-1)
            const to = destination(field.form, submitButton(field))
            if (/^https?:$/.test(to?.protocol) && to.origin !== origin) return 'unsafe_form'
            try {
              const result = await typeAndSubmit(origin, steps)
              if (result !== 'sent') clear()
              return result
            } catch {  // an unexpected error counts as a hostile page
              window.stop()
              clear()
              return 'page_changed'
            }
          }

          // Only yes-or-no facts.
          const look = (origin, codeSelector) => {
            heard = performance.now()
            const password = passwordFields(isShown)[0]
            const code = codeFields(codeSelector, isShown)[0]
            const field = code ?? password
            return {
              here: isHere(origin),
              password: !!password,
              code: !!code,
              sent,
              ready: document.readyState === 'complete',
              busy: !!(field && submitButton(field)?.disabled) || !!document.querySelector('[aria-busy=true]'),
              message: [...messages()].some(text => !oldMessages.has(text)),
            }
          }
          return { enter, look, clear }
        })(); 0
        """#

    /// Runs in the page's own world, and gets no secret. With React, a form that is not connected yet would be sent by the browser itself.
    static let isReady = #"""
        (() => {
          const hasReact = o => Object.keys(o).some(key => key.startsWith('__react'))
          const places = [document, document.body, ...document.body?.children ?? []].filter(Boolean)
          const usesReact = !!(window.__next_f || window.__NEXT_DATA__ || places.some(hasReact))
          const isShown = e => e.type === 'password' && e.getClientRects().length > 0
          const fields = [...document.querySelectorAll('input')].filter(isShown)
          return document.readyState === 'complete' && fields.length > 0 && (!usesReact || fields.some(hasReact))
        })()
        """#
}
