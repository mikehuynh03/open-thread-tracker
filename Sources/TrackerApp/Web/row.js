window.tracker = (() => {
  const $ = selector => document.querySelector(selector);
  const surface = $('.shape'), find = $('.find'), few = $('.few'), ring = $('.ring'), problem = $('.problem'), named = $('.name'), more = $('.more');
  const icons = new Map(), {rowHeight} = shape;
  let state = {threads: [], projects: []}, tucked = false, acting = false;
  let overRow = false, hovered, blockedUntil = 0, room, here, iconCount;

  function make(tag, className, ...children) {
    const node = document.createElement(tag);
    node.className = className;
    node.append(...children);
    return node;
  }

  function svg(d) {
    const node = shape.draw('svg',{viewBox:'0 0 24 24','aria-hidden':'true'});
    node.append(shape.draw('path',{d}));
    return node;
  }

  function post(type, fields) {
    window.webkit?.messageHandlers?.tracker?.postMessage({type, ...fields});
  }

  // Older recordings only carry the app label.
  const canUsePane = s => s.canUsePane ?? (s.open && s.app === undefined);

  function shown(thread) {
    const open = thread.sessions.filter(s => s.open);
    return open.find(s => s.id === popped?.id) ?? open.findLast(s => s.state === 'needsYou') ?? open.findLast(s => s.state === 'running') ?? open.at(-1);
  }

  function image(src, fallback) {
    if (!src) return fallback;
    const img = make('img', '');
    img.alt = '';
    img.draggable = false;
    img.decoding = 'async';
    img.onerror = () => {
      findMoved(true);
      img.replaceWith(fallback);
      // Without a photo the words below are fewer. Still a part of his motion while that runs.
      size(!surface.getAnimations().length);
    };
    img.src = src;
    return img;
  }

  let fan, project, order, closing, dwell, aimed, at, openedAt, folding = false;
  // Two points of his way here, each at least 6 px after the one before.
  let from, via;
  let action = Date.now(), lastOpen;
  // The act that takes him to another project, until a state says he is there, and the photo that flies ahead.
  let going, flown;
  // The card that opened by itself, or null: its session and what that asks, its number, when it came, its 8 seconds,
  // whether he has moved the pointer onto it, how many shortcuts it has, whether it took the place of another one,
  // and the sessions that ask something new beside it, for its "2 more".
  let popped = null, cards = 0;
  // What Swift said last: which sessions he has in front of him, and whether a card may come.
  let told = {seen:[],when:'now'};
  // The sessions that wait for the end of a call, a game or a locked screen, with a new question or with an answer that couldn't be sent,
  // and until when that counts as not over.
  let held = [], failed = [], quietUntil = 0;
  // Why an answer from such a card couldn't be sent, by session.
  const reasons = new Map();
  // When a card last opened by itself.
  let lastCard = -Infinity;
  // How high the line with the project's name is. 0 while the name is in the row.
  let line = 0;
  const actions = new Map(), errors = new Map();
  const rect = node => node.getBoundingClientRect();
  const distance = (a,b) => a && b ? Math.hypot(a.x-b.x,a.y-b.y) : Infinity;
  const rank = s => ({needsYou:0, running:1}[s.state] ?? 2);
  const threadsFor = name => state.threads.filter(t => t.project === name)
    .map(t => ({key:t.key,session:shown(t)})).filter(t => t.session);
  function isHeld() { return overRow || !!fan || !!finder || shape.isPulled; }

  let finder, query, rows, entered, marked;
  // Where the pointer rested when he last used the keyboard in Find.
  let restedAt;
  find.onclick = () => finder ? stopTyping() : openFind();

  function openFind(value='') {
    if (state.problem) return;
    closeCard();
    query = make('input','');
    query.type = 'search';
    query.value = value;
    query.ariaLabel = query.placeholder = 'Find a session';
    query.oninput = () => list();
    query.onkeydown = e => {
      if (e.isComposing) return;
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        restedAt = at;
        const all = [...rows.querySelectorAll('.rw')].filter(row => row === marked || !row.disabled);
        mark(all[all.indexOf(marked)+(e.key === 'ArrowDown' ? 1 : -1)]);
        marked?.scrollIntoView({block:'nearest'});
        return;
      }
      if (e.key !== 'Enter' || e.repeat || acting) return;
      if (!marked || marked.disabled || performance.now() < marked.blockedUntil) return;
      e.preventDefault();
      entered = marked.removal.session;
      stopTyping();
    };
    rows = make('div','rows');
    rows.onscroll = () => { cut(); findMoved(true); };
    finder = make('div','finder',make('label','head',svg('M17 11a6 6 0 1 1-12 0 6 6 0 1 1 12 0M20 20l-4.5-4.5'),query),rows);
    named.after(finder);
    setTyping(true);
    list();
    shape.enter(finder,0);
    query.focus();
  }

  function closeFind() {
    if (!finder) return;
    shape.leave(finder,0);
    folding = true;
    finder = rows = query = marked = null;
  }

  function status(s) {
    if (!s.open) return 'old';
    return asks(s) ? 'needs' : s.state === 'running' ? 'works' : '';
  }

  const searched = () => query.value.trim().toLowerCase();

  function lit(text) {
    const search = searched(), i = search ? text.toLowerCase().indexOf(search) : -1;
    return i < 0 ? [text] : [text.slice(0,i),make('mark','',text.slice(i,i+search.length)),text.slice(i+search.length)];
  }

  function list(expanded=false) {
    const place = expanded ? rows.scrollTop : 0, kept = expanded && marked?.dataset.thread;
    const search = searched(), first = ['needs','works','','old'];
    const found = [];
    for (const t of state.threads) {
      const s = shown(t) ?? t.sessions.at(-1);
      if ((s.title+' '+t.project).toLowerCase().includes(search)) found.push({t,is:status(s)});
    }
    found.sort((a,b) => first.indexOf(a.is)-first.indexOf(b.is));
    const count = found.filter(({is}) => is === 'old').length;
    rows.replaceChildren();
    let before;
    for (const {t,is} of found) {
      if (is === 'old' && !expanded && !search) break;
      if (is === 'old' && before !== 'old') rows.append(make('p','','The next message in a closed one costs more.'));
      const row = make('button',before === 'needs' && is !== 'needs' ? 'rw gap' : 'rw',
        shape.tile(state.projects.find(p => p.name === t.project)),make('b',''),make('small',''));
      row.dataset.thread = t.key;
      // The arrow keys move through the rows. With Tab, Enter would open another one than the marked.
      row.tabIndex = -1;
      rows.append(row);
      before = is;
    }
    if (count && !expanded && !search) {
      const more = choice('',() => { ignoreClicks(); list(true); query.focus(); },'more');
      more.append(svg('m6 9 6 6 6-6'),make('span','','Show '+count+' closed'));
      rows.append(more);
    }
    if (!found.length) rows.append(make('p','emp','No session with that name'));
    // A list that changes because he types still takes a click at once.
    rows.lies = null;
    finder.blockedUntil = 0;
    restedAt = at;
    draw();
    rows.scrollTop = place;
    marked = null;
    const all = [...rows.querySelectorAll('.rw')];
    mark(all.find(row => row.dataset.thread === kept) ?? all.find(row => !row.disabled));
  }

  function mark(row) {
    if (!row) return;
    marked?.classList.remove('on');
    row.classList.add('on');
    marked = row;
  }

  function cut() {
    rows?.classList.toggle('cut',rows.scrollTop+rows.clientHeight < rows.scrollHeight-4);
  }

  function refreshRows(open) {
    const threads = new Map(state.threads.map(t => [t.key,t]));
    for (const row of rows.querySelectorAll('.rw')) {
      const t = threads.get(row.dataset.thread);
      if (!t) {
        row.disabled = true;
        row.removal = null;
        target(row,null);
        continue;
      }
      const s = open.get(t.project)?.get(t.key) ?? t.sessions.at(-1), is = status(s);
      target(row,JSON.stringify([s.id,s.open,s.app]));
      row.removal = removal(t,s);
      row.disabled = !s.open && !s.canReopen;
      row.onclick = () => openSession(s.id,false,!s.open);
      row.classList.toggle('old',!s.open);
      const title = row.querySelector('b'), small = row.querySelector('small');
      title.replaceChildren(...lit(s.title));
      if (searched() && !title.childElementCount) title.append(make('i','',...lit(t.project)));
      small.className = is;
      small.textContent = is === 'old' ? s.problem ?? s.day : {needs:'needs you',works:'working'}[is] ?? '';
    }
  }

  function openCard(name,preferred) {
    const threads = threadsFor(name);
    if (!threads.length || tucked || state.problem || name === project?.name) return;
    const keys = threads.sort((a,b) => rank(a.session)-rank(b.session)).map(t => t.key);
    unfold(name,preferred ? [preferred,...keys.filter(key => key !== preferred)] : keys);
  }

  // `own` is what `popped` becomes.
  function unfold(name,keys,own = null) {
    // The middle, because the icon may still nod or give.
    const middle = name => { const r = rect(icons.get(name)); return r.x+r.width/2; };
    const before = project?.name, x = middle(name), direction = before ? Math.sign(x-middle(before)) : 0;
    closeCard(direction);
    popped = own;
    project = state.projects.find(p => p.name === name);
    order = keys;
    fan = make('div',popped ? 'fan popped' : 'fan');
    fan.onscroll = () => {
      findMoved(true);
      // Something else lies under the pointer now, and Swift is silent while that rests.
      if (at) pointer(at.x,at.y);
    };
    fan.style.setProperty('--c',project.colour);
    fan.style.setProperty('--k',project.ink);
    fan.style.setProperty('--on',project.ink === '#fff' ? 'color-mix(in oklab,'+project.colour+',#000 25%)' : '#fff');
    named.after(fan);
    draw();
    // Only one that opens from nothing grows out of its icon. Between two it moves like any other card.
    const photo = popped && !before ? fan.querySelector('.photo') : null;
    if (photo && !shape.still()) shape.grow(fan,photo,icons.get(name),[named,...fan.querySelectorAll('.body,.q,.ans,.clock')]);
    else {
      shape.enter(fan,direction);
      if (line && name !== before) shape.enter(named,direction);
    }
    shape.pour(project.colour,x,!!photo);
    // Between two projects of the same size only the photos move.
    shape.whenDone(arrived,[surface,fan,photo]);
  }

  const sessionOf = id => state.threads.flatMap(t => t.sessions).find(s => s.id === id && s.open);
  const wordsOf = s => JSON.stringify([s.atMenu,s.ask?.question,s.ask?.answers]);

  // Of these the sessions that still ask, each once, longest wait first.
  // Two of the same moment need an order too, or a third one would never get its turn.
  const asking = ids => [...new Set(ids)].map(sessionOf).filter(s => s && asks(s)).sort((a,b) => a.since-b.since || a.id.localeCompare(b.id)).map(s => s.id);

  // The others of the open card, in the order they get their turn: the one that has waited longest after it, and so round.
  function others() {
    const all = asking([popped.id,...popped.next]), at = all.indexOf(popped.id);
    return [...all.slice(at+1),...all.slice(0,at)];
  }

  // After each pass Swift says which sessions ask something new, which ones he has in front of him, and whether a card may come now.
  // A question that gets none here is a red dot for good, since Swift names it only once.
  function announce({fresh,seen,when}) {
    told = {seen,when};
    held = [...held,...fresh].filter(id => !seen.includes(id));
    if (when === 'never' || tucked || state.problem) {
      held = [];
      failed = [];
    }
    // Switched off in the menu, which counts at once.
    if (when === 'never' && popped) fold();
    if (when === 'later') quietUntil = performance.now()+5000;
    decide();
  }

  // An answer that couldn't be sent comes before what is new. It doesn't ask for the minute and doesn't start one.
  function decide() {
    const now = performance.now();
    if (told.when === 'later' || now < quietUntil) return;
    const isOpening = afterAnswer || [...actions.values()].some(({text}) => !text);
    if (isOpening && !popped) {
      // The failed answer waits until he is there, or he would think he had answered.
      held = [];
      return;
    }
    // Without its reason he has seen it already, on a card he opened himself.
    const back = asking(failed).filter(id => reasons.has(id) && !told.seen.includes(id)), ids = [...back,...asking(held)];
    held = [];
    failed = [];
    if (!ids.length) return;
    if (popped && (!back.length || isInUse())) {
      popped.next.push(...ids);
      return draw(true);
    }
    if (!popped && isHeld() || !back.length && now < lastCard+60000) return;
    if (bring(ids) && !back.length) lastCard = now;
  }

  // Opens the card of one session by itself, with `next` as its others. He is in some other app then. Tells whether it did.
  // Not over what he has opened himself, and above a note he points at there would be no space for it.
  function pop(id,next) {
    const session = sessionOf(id), thread = state.threads.find(t => t.sessions.includes(session));
    if (told.when === 'never' || tucked || state.problem || !session || !asks(session) || !popped && (fan || finder || shape.isPulled || isOnNote())) return false;
    stopEditing();
    // Its icon can be missing, since none comes while a card is open. The others make space for it.
    if (!icons.has(thread.project)) {
      lineUp(new Set(state.threads.filter(shown).map(t => t.project)));
      moveRing();
      ignoreClicks();
    }
    // With Reduce Motion the line stands still, but the time runs all the same.
    const clock = make('i','clock').animate([{scale:'1 1'},{scale:shape.still() ? '1 1' : '0 1'}],{duration:8000,fill:'forwards'});
    clock.onfinish = fold;
    const mine = {id,next:[...next],words:wordsOf(session),card:++cards,since:performance.now(),clock,isPointedAt:false,shortcuts:null,hasGoneOn:!!popped};
    unfold(thread.project,[thread.key],mine);
    // A little late, because a timer may be early by a hair.
    setTimeout(() => { if (popped === mine) fit(); },1010);
    return true;
  }

  // Opens the card of the first of these. The rest count on it, and so does the question that is on the card now.
  function bring(ids) { return pop(ids[0],popped ? [popped.id,...popped.next,...ids] : ids); }

  function fold() {
    const icon = icons.get(project.name);
    if (icon && !shape.still()) shape.fly(flown = fan.querySelector('.photo'),icon);
    closeCard();
    // As after a click, nothing unfolds under his pointer before he moves on.
    openedAt = at;
    draw();
  }

  // It may come up under a click that is meant for his app.
  const isFirstSecond = () => !!popped && performance.now() < popped.since+1000;

  // He points at the card or the row, or has something to do on the card.
  const isInUse = () => popped.isPointedAt || !!(editing || menu || confirming);

  // The 8 seconds stand still while he uses it.
  function runClock() {
    const {clock} = popped;
    if (isInUse()) clock.pause();
    else if (clock.playState === 'paused') clock.play();
  }

  // The buttons that say so have a shortcut. While he writes or removes something there are none.
  const shortcuts = () => [...fan.querySelectorAll('.ans kbd')].map(key => key.parentNode);

  function take(count) {
    if (popped.shortcuts === count) return;
    popped.shortcuts = count;
    post('keys',{count,card:popped.card});
  }

  // He may have pressed it for the card before this one. Other than a click it can't hit what has slid into another's place,
  // so it waits only for answers that are new.
  function press(n,card) {
    if (!popped || popped.card !== card || isFirstSecond()) return;
    const button = shortcuts()[n-1];
    if (button && performance.now() >= (button.parentNode.newUntil ?? 0)) button.onclick();
  }

  // With a direction the next project comes at once, and the surface stays.
  function closeCard(direction) {
    clearTimeout(closing);
    clearTimeout(dwell);
    closing = aimed = null;
    confirming = null;
    if (menu) { menu = null; post('menu',{name:null}); }
    removed.clear();
    if (!fan) return;
    // What went wrong has been read then. When another card takes its place it may not have been.
    if (direction === undefined) for (const node of fan.children) reasons.delete(node.removal?.session?.id);
    if (popped) {
      popped.clock.onfinish = null;
      popped.clock.pause();
      take(0);
      popped = null;
    }
    editing = null;
    shape.leave(fan,direction ?? 0);
    if (direction === undefined) {
      shape.dry();
      folding = true;
    }
    fan = project = null;
    errors.clear();
  }

  function keepOpen() {
    clearTimeout(closing);
    closing = null;
  }

  // Does the line he moves along meet the edge between the row and the photos?
  function headsForCard() {
    const r = shape.row(), edge = shape.up ? r.top : r.bottom, dx = at.x-from.x, dy = at.y-from.y;
    if ((shape.up ? -dy : dy) <= .12*Math.abs(dx)) return false;
    const x = at.x+(edge-at.y)*dx/dy;
    return x >= r.left && x <= r.right;
  }

  // Something else is in this place now, and the second half of a double click would hit it.
  function guard(node) { node.blockedUntil = performance.now()+500; }

  function target(node, key) {
    if (node.key !== undefined && node.key !== key) guard(node);
    node.key = key;
  }

  let pending, editing, typing = false, heldKey, keyboardTimer;
  const drafts = new Map(), replies = new Map();
  const canAnswer = s => !s.atMenu && (s.answerTo !== undefined || canUsePane(s));
  function answerFor(s) {
    const reply = replies.get(s.id);
    // The answer itself brings the next reply, and `Sent` stays in its place until it ends.
    return reply && (reply.sent || reply.ask === s.reply) ? reply : null;
  }

  function cancel() {
    clearTimeout(pending.timer);
    pending.reply.note.remove();
    replies.delete(pending.reply.id);
    pending = null;
  }

  function send() {
    const {reply} = pending, {id,ask,target,text} = reply;
    clearTimeout(pending.timer);
    pending = null;
    reply.note.settle(reply.note.text);
    actions.set(++action,reply);
    acting = true;
    post('answer',{id,ask,target:target ?? null,text,action});
  }

  function answer(session,text) {
    if (!text || state.problem || answerFor(session)) return;
    if (pending) send();
    stopEditing();
    const reply = {id:session.id,ask:session.reply,target:session.answerTo,text,wasPopped:!!popped}, next = popped ? others() : [];
    reply.note = note('Sending: '+text,{lasts:5000,onUndo() {
      cancel();
      if (!reply.wasPopped || !bring([reply.id])) draw();
    }});
    replies.set(reply.id,reply);
    reasons.get(reply.id)?.remove();
    reasons.delete(reply.id);
    pending = {reply,timer:setTimeout(() => { send(); draw(true); },5000)};
    if (!popped) draw();
    else if (!pop(next[0],next)) fold();
  }

  function answerEnded(done,message) {
    const forget = () => {
      done.note.remove();
      if (replies.get(done.id) === done) replies.delete(done.id);
    };
    if (message) {
      forget();
      const mine = failure(done.id,message), session = sessionOf(done.id);
      // He is in another app by now and would think he had answered.
      if (done.wasPopped && told.when !== 'never' && !tucked && !state.problem && session) {
        mine.words = wordsOf(session);
        reasons.set(done.id,mine);
        failed = [...failed,done.id];
        decide();
      }
    } else {
      if (drafts.get(done.id)?.trim() === done.text) drafts.delete(done.id);
      done.sent = true;
      done.note.settle('Sent: '+done.text);
      setTimeout(() => { forget(); draw(true); },1500);
    }
  }

  function choice(text,click,kind='') {
    const button = make('button',kind,text);
    button.onclick = click;
    return button;
  }

  function answers(slot,session) {
    const {id,ask,reply,atMenu,answerTo} = session;
    // At a menu he can't answer here, in Orca neither.
    const app = canAnswer(session) ? undefined : session.app ?? 'Orca';
    const asked = JSON.stringify([id,app,answerTo,reply,ask?.question,ask?.answers]), key = asked+(editing?.id === id);
    if (slot.key === key) return;
    target(slot,key);
    if (slot.asked && slot.asked !== asked) slot.newUntil = performance.now()+500;
    slot.asked = asked;
    slot.replaceChildren();
    if (!ask && !atMenu) return;
    const withShortcut = (button,n = 1) => {
      if (popped && n <= 3) button.prepend(make('kbd','','⌃⌥'+n));
      return button;
    };
    if (app !== undefined) {
      if (app) slot.append(withShortcut(choice('Open in '+app,() => openSession(id),'go')));
      return;
    }
    if (ask.answers.length) {
      ask.answers.forEach((text,i) => slot.append(withShortcut(choice(text,() => answer(session,text),i ? '' : 'go'),i+1)));
      return;
    }
    const start = () => {
      editing = {id,reply,target:answerTo};
      keepOpen();
      setTyping(true);
      draw();
    };
    const draft = drafts.get(id)?.trim();
    if (editing?.id !== id) {
      slot.append(withShortcut(choice(draft || 'Say anything',start,'field')),choice('Send',draft ? () => answer(session,draft) : start,'go'));
      return;
    }
    const input = make('input','');
    input.value = drafts.get(id) ?? '';
    input.placeholder = 'Say anything';
    input.ariaLabel = 'Reply';
    input.oninput = () => drafts.set(id,input.value);
    const submit = () => answer(session,input.value.trim());
    input.onkeydown = e => { if (e.key === 'Enter' && !e.repeat && !e.isComposing) submit(); };
    slot.append(input,choice('Send',submit,'go'));
    input.focus();
  }

  function stopEditing() {
    if (!editing) return;
    editing = null;
    setTyping(false);
    if (at && !popped) pointer(at.x,at.y);
  }

  function stopTyping() {
    closeFind();
    stopEditing();
    draw();
  }

  function setTyping(on) {
    if (on) entered = null;
    else if (!typing) return;
    typing = on;
    clearTimeout(keyboardTimer);
    keyboardTimer = 0;
    if (on) return post('typing',{on});
    if (heldKey) giveKeyboardBackSoon();
    else giveKeyboardBack();
  }

  function giveKeyboardBack() {
    clearTimeout(keyboardTimer);
    keyboardTimer = 0;
    heldKey = null;
    post('typing',{on:false});
    openEntered();
  }

  function openEntered() {
    const session = entered;
    entered = null;
    if (session) openSession(session.id,false,!session.open);
  }

  // Enter and Escape close the box when they go down. Their repeats would then go to the app in front, which may be Orca.
  function giveKeyboardBackSoon() {
    clearTimeout(keyboardTimer);
    keyboardTimer = setTimeout(giveKeyboardBack, 2000);
  }

  // He clicked into another window.
  function lostKeyboard() {
    entered = null;
    heldKey = null;
    if (keyboardTimer) giveKeyboardBack();
    stopTyping();
  }

  addEventListener('keydown', event => {
    if (event.key !== 'Enter' && event.key !== 'Escape') return;
    heldKey = event.key;
    // Nothing takes a repeat while the shape folds, and macOS would beep.
    if (keyboardTimer || folding) event.preventDefault();
    if (keyboardTimer) giveKeyboardBackSoon();
  }, true);
  // Tab can take him from the box to the button beside it.
  addEventListener('keydown', event => { if (event.key === 'Escape' && !event.repeat) stopTyping(); });
  addEventListener('keyup', event => {
    if (event.key !== heldKey) return;
    heldKey = null;
    if (keyboardTimer) giveKeyboardBack();
    // Only the keyboard waits until Find has folded.
    else openEntered();
  }, true);

  // A press anywhere else on the shape would take the answer box out of focus.
  addEventListener('mousedown', event => {
    if (!event.target.closest('input')) event.preventDefault();
  });

  shape.onPull(() => {
    overRow = false;
    closeFind();
    closeCard();
    dropPhoto();
    draw();
  }, (place, to) => {
    post('place',place);
    // As after a click, nothing unfolds before he moves on. While the row is tucked Swift is silent about the pointer.
    openedAt = at = tucked ? null : to;
    overRow = !!at && isOnRow(at.x,at.y);
    // Until it has arrived the panel shows the whole page.
    folding = true;
    moveRing();
    draw();
  });

  let source, menu, confirming, overPhoto;
  // What stands in a photo's place since he removed it: the note with its Undo, or null when that is over.
  const deletions = new Map(), removed = new Map();

  function drawn(kind,title,d) {
    const button = make('button',kind,svg(d));
    button.title = title;
    return button;
  }

  function removal(thread,session) {
    const ids = thread.sessions.filter(s => s.open).length > 1 ? [session.id] : thread.sessions.map(s => s.id);
    return {key:thread.key,project:thread.project,session,ids};
  }

  function remove(item) {
    if (state.problem || !item) return;
    stopEditing();
    keepOpen();
    if (!item.session.working) return sendDelete(item);
    if (finder) {
      closeFind();
      overRow = false;
      draw();
      if (!threadsFor(item.project).some(t => t.key === item.key && t.session.id === item.session.id)) {
        failure(item.session.id,'That session moved. Open it to check.');
        return draw();
      }
      openCard(item.project,item.key);
      // With Reduce Motion it has looked at the pointer already, and that still lies where the row of Find was.
      keepOpen();
    }
    confirming = item;
    draw();
  }

  function confirmRemoval(slot) {
    if (slot.key === confirming) return;
    target(slot,confirming);
    const keep = () => { confirming = null; draw(); pointer(at.x,at.y); };
    slot.replaceChildren(choice('Yes, remove',() => sendDelete(confirming),'go'),choice('Keep it',keep));
  }

  function sendDelete({ids,session,key}) {
    confirming = null;
    if (pending && ids.includes(pending.reply.id)) cancel();
    const number = ++action;
    const mine = note('Removed “'+session.title+'”',{lasts:8000,onUndo() {
      mine.remove();
      deletions.get(number).undone = true;
      post('undo',{action:number});
      draw();
    }});
    deletions.set(number,{note:mine,key,ids});
    removed.set(key,mine);
    const close = canUsePane(session) ? [session.id] : [];
    post('delete',{ids,close,asked:session.working ? [session.id] : [],action:number});
    update(source,false);
    if (fan) pointer(at.x,at.y);
  }

  function restore(item) {
    removed.delete(item.key);
    if (fan && !popped && !order.includes(item.key) && source.threads.some(t => t.key === item.key && t.project === project.name && shown(t))) {
      order.push(item.key);
    }
  }

  function deleteEnded(number,messages) {
    const item = deletions.get(number);
    if (!item) return;
    deletions.delete(number);
    item.note.remove();
    if (item.undone || Object.keys(messages).length) restore(item);
    else if (removed.get(item.key) === item.note) {
      if (source.threads.some(t => t.key === item.key && shown(t))) removed.delete(item.key);
      else removed.set(item.key,null);
    }
    for (const id of item.ids) if (Object.hasOwn(messages,id)) failure(id,messages[id]);
    update(source,false);
  }

  function context(e) {
    e.preventDefault();
    const node = e.target.closest('[data-thread]');
    if (!node?.removal || menu || confirming || state.problem || blocked(node) || blocked(finder)) return;
    keepOpen();
    menu = node.removal;
    if (popped) runClock();
    post('menu',{name:menu.session.title});
  }

  function menuEnded(chosen) {
    const item = menu;
    menu = null;
    if (!item) return;
    if (chosen) remove(item);
    else if (at) pointer(at.x,at.y);
  }
  addEventListener('contextmenu',context);

  // News of the same words leaves their node alone, and with it how far he scrolled.
  function write(node, text) {
    if (node.textContent !== text) node.textContent = text;
  }

  function photo(node, session) {
    const {id,title,picture,ask,reply,atMenu,app,appIcon} = session;
    target(node,JSON.stringify([id,app,session.answerTo,session.page,ask && reply,ask?.question,ask?.answers]));
    const [frame,where,q,said,slot,page] = ['.photo','.in','.q','.said','.ans','.pg'].map(selector => node.querySelector(selector));
    const hit = node.querySelector('.hit');
    hit.ariaLabel = 'Open '+title;
    hit.onclick = () => openSession(id);
    if (!frame.cover || frame.picture !== picture) {
      frame.cover = make('div','cover',make('span',''),make('i','',image(project.icon,project.letter)));
      frame.replaceChildren(image(picture,frame.cover));
      frame.picture = picture;
    }
    write(frame.cover.firstChild,title);
    // Without another app it is in Orca. An empty one isn't known.
    const inside = app ?? 'Orca', label = [session.agent,inside && 'in '+inside].filter(Boolean).join(' ');
    if (where.app !== label || where.icon !== appIcon) {
      where.replaceChildren(...label ? [image(appIcon,''),make('span','',label)] : []);
      where.app = label;
      where.icon = appIcon;
    }
    node.querySelector('.bin').ariaLabel = 'Remove '+title;
    page.hidden = !session.page;
    page.ariaLabel = 'Open '+title+' with its Lavish page';
    page.onclick = () => openSession(id,true);
    const asked = confirming?.key === node.dataset.thread, answer = asked ? null : answerFor(session), error = errors.get(id) ?? reasons.get(id);
    const question = asked ? (confirming.session.atMenu ? 'Waiting at a menu. Close it' : 'Still running. Stop it')+' and remove it?'
      : answer ? '' : atMenu ? 'Waiting at a menu' : ask?.question ?? '';
    if (asked) confirmRemoval(slot);
    else answers(slot,answer || atMenu && !popped ? {...session,ask:null,atMenu:false} : session);
    target(said,answer?.note ?? null);
    said.hidden = !answer;
    if (answer) write(said.querySelector('span'),answer.sent ? answer.note.text : answer.text);
    hold(said,answer?.note);
    write(q,question);
    write(node.querySelector('b'),title);
    write(node.querySelector('.error'),error?.text ?? '');
    node.notes = [answer?.note,error];
  }

  function drawCard() {
    const keys = order.slice(0,2), rest = popped ? others().length : order.length-keys.length;
    const previous = new Map([...fan.children].map(node => [node.dataset.thread,node]));
    keys.forEach((key,index) => {
      let node = previous.get(key);
      if (!node) {
        const bin = drawn('bin','Remove','M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 11v5M14 11v5');
        bin.onclick = () => remove(node.removal);
        const body = make('div','body',make('p','in'),make('b',''),make('p','error'),
          drawn('pg','Open with its Lavish page','M6 3h8l4 4v14H6zM14 3v4h4M9 12h6M9 16h6'));
        node = make('div','item',make('div','top',make('button','hit'),make('div','photo'),body,bin),make('p','q'),
          make('div','said',svg('m5 12.5 4.5 4.5L19 7.5'),make('span','')),make('div','ans'),make('div','lost',make('span','','Removed')));
        node.dataset.thread = key;
        if (popped) node.querySelector('.ans').after(popped.clock.effect.target);
        // It comes into photos that are already open.
        if (previous.size) guard(node);
        fan.insertBefore(node,fan.children[index] ?? null);
      }
      const thread = state.threads.find(t => t.key === key);
      const isLost = removed.has(key), lost = node.lastChild, session = !isLost && thread && shown(thread);
      node.classList.toggle('removed',isLost);
      lost.hidden = !isLost;
      hold(lost,removed.get(key));
      node.classList.toggle('gone',!isLost && !session);
      node.inert = !isLost && !session;
      node.removal = session && removal(thread,session);
      node.notes = [removed.get(key)];
      if (session) photo(node,session);
      else target(node,null);
    });
    write(named.firstChild,project.name);
    more.hidden = !rest;
    write(more,popped ? rest+' more' : '+'+rest);
    more.ariaLabel = more.title = rest+' more'+(popped ? ', show the next' : ' in '+project.name);
  }
  more.onclick = () => {
    if (popped) return pop(others()[0],[popped.id,...popped.next]);
    ignoreClicks();
    openFind(project.name);
  };

  // What he can still undo, or has to read. Each has one Undo, which stands in the photo's place or in the note under the shape.
  const notes = new Set();
  // The ones under the shape, from top to bottom.
  let hanging = [];
  const noteHeight = 46, noteGap = 8, shapeGap = 12;

  function note(text, {onUndo, lasts} = {}) {
    const words = make('span','',text), node = make('div','note',words);
    node.setAttribute('role','status');
    const mine = {text, node, acts:[],
      settle(text) {
        mine.text = words.textContent = text;
        for (const act of mine.acts) act.remove();
        mine.acts = [];
      },
      // Out of the page with the next `draw`.
      remove() {
        mine.settle(mine.text);
        notes.delete(mine);
      }};
    if (onUndo) {
      mine.acts = [choice('Undo',onUndo,'undo')];
      if (!shape.still()) {
        const time = make('i','time');
        time.animate([{scale:'1 1'},{scale:'0 1'}],lasts);
        mine.acts.push(time);
      }
    }
    notes.add(mine);
    return mine;
  }

  let newUndo;
  function hold(slot, mine) {
    if (!mine?.acts.length || mine.acts[0].parentNode === slot) return;
    slot.append(...mine.acts);
    newUndo = mine.acts[0];
  }

  const isInSight = mine => !!fan && [...fan.children].some(node => node.notes.includes(mine));
  // One that is over still hangs there until the next `draw`.
  const isOnNote = () => !!at && hanging.some(mine => mine.place && notes.has(mine) && isIn(mine.place,at.x,at.y));

  // How far it is from the row's outer edge. That stays the same when the page gets another size.
  const noteAway = ({place,away}) => place ? away : Infinity;

  // Tells whether one has moved.
  function hang(stay, news) {
    const r = shape.goal(), edge = shape.up ? 'top' : 'bottom';
    let from = r.height+shapeGap, moved = false;
    if (stay) hanging.sort((a,b) => noteAway(a)-noteAway(b));
    for (const mine of hanging) {
      const {node,place} = mine;
      hold(node,mine);
      node.style.left = shape.left ? r.left+'px' : '';
      node.style.right = shape.left ? '' : innerWidth-r.right+'px';
      if (!node.isConnected) document.body.append(node);
      if (stay && place) from = mine.away;
      mine.away = from;
      const {top} = mine.place = shape.beside(from,node.offsetWidth,noteHeight);
      if (top !== place?.top) {
        guard(node);
        if (!place) {
          // It comes out from under the shape's edge, which may still be on its way.
          node.style.transitionProperty = 'none';
          node.style.translate = '0 '+(top-r[edge]+rect(surface)[edge])+'px';
          rect(node);
        }
        node.style.transitionProperty = news ? 'none' : '';
        node.style.translate = '0 '+top+'px';
        moved = true;
      }
      from += noteHeight+noteGap;
    }
    return moved;
  }

  function fit() {
    const r = shape.goal(), badge = few.querySelector('b');
    // With space for the tools, so the panel stays as it is when he points at the row.
    const tools = tucked || state.problem || surface.matches('.open') ? 0 : 80;
    const size = shape.isPulled || fan || folding || finder || hanging.length || spot || (tucked && surface.matches('.turning')) ? {}
      : surface.hidden ? {x:0,y:0,width:1,height:1} : shape.room(tools);
    if (room !== JSON.stringify(size)) {
      room = JSON.stringify(size);
      post('room',size);
    }
    const hot = hanging.map(mine => mine.place);
    // In the first second only what was there before the card: the icons with their margin, without the tools.
    // One that has gone on from another question may lie under his pointer already, so all of it stays hot.
    if (!surface.hidden) hot.unshift(isFirstSecond() && !popped.hasGoneOn ? shape.row(9+icons.size*49) : r);
    // It sticks out of the collapsed icon by 6 px.
    if (tucked && !surface.hidden && !badge.hidden) hot.push(new DOMRect(r.right+6-badge.offsetWidth,r.top-6,badge.offsetWidth,badge.offsetHeight));
    if (spot) hot.push(spot);
    post('hot',{rects:hot.map(r => r.toJSON())});
  }

  function failure(id,message) {
    const mine = note(message);
    errors.set(id,mine);
    setTimeout(() => {
      if (errors.get(id) === mine) errors.delete(id);
      mine.remove();
      draw(true);
    },5000);
    return mine;
  }

  // What he opens on a card that came by itself while answers are on their way. He is on his way there, so it isn't lost.
  let afterAnswer;
  // Swift frees the row after each action, and at once the next answer has its turn. An open would find it busy then.
  const isSending = () => acting || [...actions.values()].some(({text}) => text);
  function openAfterwards() {
    if (!afterAnswer || isSending()) return;
    const {id,page} = afterAnswer;
    afterAnswer = null;
    openSession(id,page);
  }

  function setActing(on) {
    acting = on;
    openAfterwards();
  }

  function openSession(id,page=false,reopen=false) {
    if (popped && isSending()) {
      afterAnswer = {id,page};
      return fold();
    }
    if (!id || acting || state.problem) return;
    if (lastOpen?.id === id && performance.now() < lastOpen.until) return;
    closeFind();
    lastOpen = {id,until:performance.now()+500};
    acting = true;
    going = {id,page,project:state.threads.find(t => t.sessions.some(s => s.id === id))?.project};
    actions.set(++action,going);
    post('open',{id,page,reopen,action});
    const icon = icons.get(going.project), photo = fan && [...fan.children].find(node => node.removal?.session?.id === id)?.querySelector('.photo');
    if (photo && icon && !shape.still()) shape.fly(flown = photo,icon);
    else if (icon) shape.land(icon);
    closeCard();
    openedAt = at;
    draw();
  }

  function actionEnded(number,message) {
    const done = actions.get(number);
    if (!done) return;
    actions.delete(number);
    if (done.text) answerEnded(done,message);
    else {
      if (message) {
        openedAt = null;
        failure(done.id,message);
      }
      const settle = () => {
        if (going !== done) return;
        going = null;
        moveRing();
      };
      // With a page, Orca has mostly switched before anything goes wrong.
      if (message && !done.page) settle();
      else setTimeout(settle,4000);
    }
    openAfterwards();
    draw();
  }

  // Not by what lies under the pointer: he can be faster than the surface.
  const isIn = (r,x,y) => x>=r.left && x<r.right && y>=r.top && y<r.bottom;
  const isOnRow = (x,y) => !surface.hidden && isIn(shape.row(),x,y);

  function pointer(x,y) {
    if (shape.isPulled) return;
    const wasOnNote = isOnNote();
    at = {x,y};
    from ??= via ??= at;
    if (distance(at,via)>=6) { from = via; via = at; }
    if (distance(at,openedAt)>=24) openedAt = null;
    // While the icons fly to their places, one that passes by isn't what he points at. `tuck` looks again when they are there.
    const look = () => surface.matches('.turning') ? null : document.elementFromPoint(x,y);
    let under = look();
    const photo = under?.closest('.item');
    if (photo !== overPhoto) {
      overPhoto?.classList.remove('hover');
      photo?.classList.add('hover');
      overPhoto = photo;
      // Only now its bin can be hit.
      under = look();
    }
    const next = under?.closest('button');
    if (next !== hovered) {
      hovered?.classList.remove('hover');
      next?.classList.add('hover');
      hovered = next;
    }
    if (distance(at,restedAt)>=6) {
      restedAt = null;
      if (next?.matches('.rw:enabled')) mark(next);
    }
    const was = overRow;
    overRow = isOnRow(x,y);
    if (was && !isHeld()) draw();
    else if (was !== overRow || wasOnNote && !isOnNote()) { findMoved(true); size(); }
    if (state.problem || tucked || typing || menu || confirming) return;
    let icon = under?.closest('.p');
    if (openedAt || icon?.dataset.pj === project?.name) icon = null;
    // Crossing the other icons on the way to a photo isn't a choice, and neither is rushing past.
    if (icon !== aimed?.icon || distance(at,aimed) > (fan && !popped ? 6 : 60)) {
      clearTimeout(dwell);
      aimed = {...at,icon};
      if (icon) dwell = setTimeout(() => openCard(icon.dataset.pj),100);
    }
    // One that came by itself stays until he rests on another icon.
    if (!fan || popped) return;
    if (icon && !headsForCard()) openCard(icon.dataset.pj);
    const r = shape.goal();
    if (x>=r.left-8 && x<=r.right+8 && y>=r.top-8 && y<=r.bottom+8 || isOnNote()) {
      keepOpen();
    } else closing ||= setTimeout(() => { closeCard(); draw(); },350);
  }

  const asks = s => s.state === 'needsYou' && !answerFor(s);
  // Swift can send the same project with its keys in a different order.
  const projectFields = ['name','colour','ink','tile','letter','icon'];

  const openProjects = open => state.projects.filter(p => open.has(p.name)).sort((a,b) => a.name.localeCompare(b.name));

  // An icon for every open project, from A to Z.
  function lineUp(open) {
    for (const [name, button] of icons) {
      if (open.has(name)) continue;
      button.remove();
      icons.delete(name);
    }
    let before = ring;
    for (const p of openProjects(open).toReversed()) {
      let button = icons.get(p.name);
      if (!button) {
        button = make('button', 'p');
        button.dataset.pj = p.name;
        icons.set(p.name, button);
      }
      const look = JSON.stringify(p,projectFields);
      if (button.dataset.look !== look) {
        button.querySelector('.tile')?.remove();
        button.prepend(shape.tile(p));
        button.dataset.look = look;
      }
      if (button.nextSibling !== before) before.before(button);
      before = button;
    }
  }

  // `news` is a state from Swift, in contrast to something he does.
  function draw(news) {
    // His scroll can already have happened while its event is still on the way.
    if (fan || rows?.lies) findMoved(true);
    // In the middle of a motion news only changes where that goes. Asked before anything is drawn, or the first state would fade in.
    news &&= !surface.getAnimations().length;
    if (fan && order.slice(0,2).every(key => removed.get(key) === null)) closeCard();
    const open = new Map(), waiting = [];
    for (const thread of state.threads) {
      const session = shown(thread);
      if (!session) continue;
      const name = thread.project;
      if (!open.has(name)) open.set(name,new Map());
      open.get(name).set(thread.key,session);
      if (!state.problem && asks(session)) waiting.push({project:name,since:session.since ?? Infinity});
    }
    waiting.sort((a,b) => a.since-b.since);
    const needsAnswer = new Set(waiting.map(t => t.project));
    // Also while a photo flies, or its icon could move away from under it.
    const held = (isHeld() || !!flown?.isConnected) && !state.problem;
    const row = openProjects(open);
    surface.hidden = !state.problem && !state.threads.length && !held;
    surface.classList.toggle('grey', !!state.problem);
    problem.hidden = !state.problem;
    write(problem,state.problem || '');
    if (!held) lineUp(open);
    fromCorner().forEach((button,place) => {
      // How far it is to the middle of the collapsed icon, and how long it waits before it goes there.
      button.style.setProperty('--in', (shape.left ? -1 : 1)*(place*49+1)+'px');
      button.style.setProperty('--late', (icons.size-1-place)*14+'ms');
    });
    if (!held || going) moveRing();
    for (const [name, button] of icons) {
      const group = open.get(name);
      const sessions = group ? [...group.values()] : [];
      const needs = needsAnswer.has(name);
      const run = !state.problem && sessions.some(s => s.state === 'running');
      for (const [kind,on] of [['dot',needs],['run',run]]) {
        const dot = button.querySelector('.'+kind);
        if (!on) dot?.remove();
        // A new icon comes with its dot.
        else if (!dot) button.append(make('span',kind + (kind==='dot' && button.ariaLabel ? ' pop' : '')));
      }
      button.querySelector('.dot')?.classList.toggle('first',name === waiting[0].project);
      button.ariaLabel = name + ', ' + sessions.length + ' open' + (needs ? ', needs you' : '');
      button.ariaExpanded = String(project?.name === name);
      const first = project?.name === name
        ? order.filter(key => !removed.has(key)).map(key => group?.get(key)).find(Boolean)
        : sessions.reduce((best,s) => !best || rank(s) < rank(best) ? s : best, null);
      const id = first?.id;
      if (held) target(button,id);
      else button.key = id;
      button.onclick = () => {
        if (!finder) return openSession(id);
        ignoreClicks();
        stopTyping();
      };
      button.disabled = !!state.problem || !sessions.length;
    }
    drawFew(row,waiting);
    find.ariaExpanded = String(!!finder);
    if (fan) drawCard();
    if (popped) {
      runClock();
      take(shortcuts().length);
    }
    if (finder) refreshRows(open);
    size(news);
  }

  // The icons, from the side where the row hangs.
  function fromCorner() {
    const row = [...surface.querySelectorAll('.p')];
    return shape.left ? row : row.reverse();
  }

  function moveRing() {
    // A project whose session he reopens has no icon before the next state.
    const name = icons.has(going?.project) ? going.project : state.here;
    const place = fromCorner().indexOf(icons.get(name));
    for (const button of icons.values()) button.ariaCurrent = button.dataset.pj === name && !state.problem ? 'true' : null;
    ring.toggleAttribute('hidden', place < 0 || !!state.problem);
    const to = 'translateX('+(shape.left ? 49 : -49)*place+'px)';
    if (ring.style.transform !== to) {
      // It glides when he goes to another project. When only the row changed, it jumps along with its icon.
      ring.style.transitionProperty = here === name ? 'opacity' : '';
      ring.style.transform = to;
    }
    here = name;
  }

  function drawFew(row,waiting) {
    const count = waiting.length, badge = few.querySelector('b');
    badge.hidden = !count;
    write(badge,count > 99 ? '99+' : String(count));
    few.ariaLabel = 'Show the row' + (count ? ', '+count+(count === 1 ? ' needs' : ' need')+' you' : '');
    const front = row.find(p => p.name === waiting[0]?.project) ?? row.find(p => p.name === state.here) ?? row[0];
    const pile = row.length ? [front,...row.filter(p => p !== front)].slice(0,3) : [];
    const look = JSON.stringify(pile,projectFields);
    if (few.dataset.look === look) return;
    few.dataset.look = look;
    const [left,right,top] = few.querySelectorAll('g');
    [top,left,right].forEach((slot,i) => slot.replaceChildren(...pile[i] ? [shape.tile(pile[i],!i)] : []));
  }

  function size(news) {
    const row = icons.size ? icons.size*49-9 : 0;
    // The tools stay in while he pulls, or the icons would jump when they have to come out on the other side.
    const open = !tucked && !state.problem && (!row || isHeld() && !shape.isPulled);
    surface.classList.toggle('open',open);
    surface.style.setProperty('--icons',row+'px');
    // Icons that came while he held the row are at their places at once, so the surface has to be there too.
    const jump = news || icons.size > iconCount && 'width';
    iconCount = icons.size;
    let width = 18+row+(state.problem ? problem.offsetWidth : open ? 80 : 0), height = rowHeight;
    if (tucked) width = height = 56;
    // Two photos, or a long name beside the tools and the icons.
    shape.hang(tucked ? 0 : Math.max(516,280+row));
    // They are gone while he pulls, and come out again where he lets go.
    const hangs = mine => !shape.isPulled && !isInSight(mine);
    for (const mine of hanging) if (!notes.has(mine) || !hangs(mine)) { mine.node.remove(); mine.place = null; }
    hanging = [...notes].filter(hangs);
    // No note moves while he points at one, and then the shape ends above them. Tucked away, only Swift would know that he does.
    // But a card that goes on needs its own height: its shortcuts would press what he can't see.
    const isNewCard = popped && fan.tallest === undefined;
    const stay = isOnNote() && !isNewCard || tucked && !surface.matches('.turning');
    const space = hanging.length && shapeGap-noteGap+hanging.length*(noteHeight+noteGap), free = shape.free();
    const two = !!fan && fan.children.length > 1, unfolded = fan ?? finder;
    let limit = Math.max(0,stay ? Math.min(...hanging.map(noteAway))-shapeGap-rowHeight : free.height-space);
    // Beside the icons there is only space for the name over two photos. At the bottom he wants it in the upper left corner.
    line = !fan || two && !shape.up ? 0 : shape.up ? 40 : 32;
    if (line > limit) line = 0;
    limit -= line;
    surface.classList.toggle('named',two || !!line);
    if (fan) {
      // Both keep it while they fade out.
      for (const node of [surface,fan]) node.classList.toggle('titled',!!line);
      named.style.color = line ? project.ink : '';
      named.style.width = named.style.bottom = '';
    }
    if (unfolded) {
      // From left to right: margin, name, gap, tools, icons, margin.
      const withName = two && !line ? 21+named.offsetWidth+12+80+row+9 : 0;
      width = Math.min(free.width,Math.max(width,finder ? 440 : two ? 516 : 334,withName));
      unfolded.style.width = width+'px';
      unfolded.style.maxHeight = limit+'px';
      if (fan) {
        // Never lower than it was, or it would slip away from under the pointer.
        fan.style.minHeight = Math.min(fan.tallest ?? 0,limit)+'px';
        fan.tallest = Math.max(fan.tallest ?? 0,fan.offsetHeight);
        // Only at the moment it comes there. After that he may scroll it away.
        if (fan.contains(newUndo)) newUndo.scrollIntoView({block:'nearest'});
        newUndo = null;
        // From the row's outer corner like the photos, so it stays with them while the surface is still on its way.
        if (line) named.style.width = width+'px';
        if (line && shape.up) named.style.bottom = rowHeight+fan.offsetHeight+'px';
      } else cut();
      height += line+unfolded.offsetHeight;
    }
    const extra = unfolded ? width-row-18 : 0;
    const isNew = shape.resize(width,height,tucked ? news : jump,extra,two && !line ? named.offsetWidth : 0);
    // What leaves keeps the place it had.
    if (unfolded) for (const node of [unfolded,named]) node.style.setProperty('--at',shape.outset+'px');
    const moved = hang(stay,news);
    fit();
    findMoved();
    if (folding || (isNew || moved) && !news) shape.whenDone(arrived,[surface,flown,...hanging.map(mine => mine.node)]);
  }

  // What has slid under his resting pointer takes no click for a moment, whatever moved it. Only what he scrolls himself does.
  // The places come from the layout, since a rect lies while something moves.
  function findMoved(isHis) {
    const unfolded = fan ?? finder, scroller = fan ?? rows;
    if (!unfolded || isHis && scroller.scrollTop === (scroller.scrolled ?? 0)) return;
    scroller.scrolled = scroller.scrollTop;
    const {x,y,bottom} = shape.beside(rowHeight+(shape.up ? 0 : line),unfolded.offsetWidth,unfolded.offsetHeight);
    const look = (node,part,left,top,high) => {
      const was = part.lies, now = part.lies = high ? {at:[left,part.offsetWidth,top].join(),top:Math.max(top,y),bottom:Math.min(top+high,bottom)} : null;
      // What comes in sight at the edge is as new there as what has moved.
      if (!isHis && was && now && (was.at !== now.at || was.top > now.top || was.bottom < now.bottom)) guard(node);
    };
    if (finder) return look(finder,rows,x,y+rows.offsetTop-rows.scrollTop,rows.scrollHeight);
    for (const item of fan.children) for (const part of item.querySelectorAll('.top,.ans,.said')) {
      look(item,part,x+item.offsetLeft,y+item.offsetTop+part.offsetTop-fan.scrollTop,part.offsetHeight);
    }
  }

  // The surface has the size that something he did gave it.
  function arrived() {
    // A click while the photos still unfolded gets here before the flight has landed. Then it comes again.
    if (folding && !flown?.isConnected) {
      folding = false;
      if (typing && !editing && !finder) setTyping(false);
      draw(true);
    }
    // He was faster than the surface: now what he points at is there. But a card that came by itself waits until he moves.
    if (at && !popped) pointer(at.x,at.y);
  }

  // The icon it is flying to goes away.
  function dropPhoto() {
    for (const motion of flown?.getAnimations() ?? []) motion.cancel();
  }

  function tuck(on) {
    if (tucked === on) return;
    closeFind();
    closeCard();
    dropPhoto();
    tucked = on;
    if (on) {
      held = [];
      failed = [];
    }
    overRow = false;
    // Swift is silent about the pointer while the row is tucked, so its last place is old.
    at = null;
    surface.classList.toggle('turning',!surface.hidden);
    surface.classList.toggle('tucked',on);
    draw();
    shape.whenDone(() => {
      surface.classList.remove('turning');
      // The panel gets smaller only now, or it would cut the surface off.
      fit();
      if (at) pointer(at.x,at.y);
    },[surface,...icons.values()]);
  }

  // Something else lies under the pointer now, and a double click would hit it.
  function ignoreClicks() { blockedUntil = performance.now()+500; }

  function blocked(node) {
    // The tools come out with the card.
    if (isFirstSecond() && node?.closest('.fan,.more,.tool')) return true;
    // While the last project fades out, the next one can light under his pointer but a press might be meant for either.
    if (node?.closest('.fan') && [...surface.querySelectorAll('.fan[inert]')].some(old => +getComputedStyle(old).opacity)) return true;
    return node?.closest('[inert]') || performance.now() < Math.max(blockedUntil,node?.blockedUntil ?? 0);
  }
  let spot, spotTimer;
  addEventListener('click', e => {
    // What he clicked may close. The second half of a double click would then go to Orca.
    if (e.detail) {
      clearTimeout(spotTimer);
      spot = new DOMRect(e.clientX-6,e.clientY-6,12,12);
      spotTimer = setTimeout(() => { spot = null; fit(); },500);
    }
    if (e.ctrlKey) context(e);
    if (e.ctrlKey || blocked(e.target.closest('.item,.note,.p,.more,.rw,.tool')) || blocked(e.target.closest('.ans,.said')) || blocked(e.target.closest('.finder'))) e.stopPropagation();
  }, true);
  $('.tuck').onclick = few.onclick = () => {
    ignoreClicks();
    tuck(!tucked);
    post('tuck',{on:tucked});
  };
  addEventListener('resize',() => draw(true));

  function update(next, news = true) {
    const quiet = new Set(state.problem || next.problem ? [] : state.threads.flatMap(t => t.sessions).filter(s => s.open && s.state !== 'needsYou').map(s => s.id));
    source = next;
    for (const item of deletions.values()) if (item.undone) restore(item);
    const hidden = new Set([...deletions.values()].filter(d => !d.undone).flatMap(d => d.ids));
    state = !hidden.size ? next : {...next,threads:next.threads.map(t => ({
      ...t,sessions:t.sessions.filter(s => !hidden.has(s.id))
    })).filter(t => t.sessions.length)};
    if (pending && state.threads.some(t => t.sessions.some(s => s.id === pending.reply.id && s.open && (!canAnswer(s) || s.answerTo !== pending.reply.target)))) cancel();
    if (confirming && !state.threads.some(t => t.key === confirming.key && shown(t)?.id === confirming.session.id && canUsePane(shown(t)))) {
      confirming = null;
      if (at) pointer(at.x,at.y);
    }
    if (editing && !state.threads.some(t => {
      const s = shown(t);
      return s?.id === editing.id && canAnswer(s) && s.answerTo === editing.target && s.reply === editing.reply && s.ask && !s.ask.answers.length;
    })) stopEditing();
    if (state.problem) { entered = null; closeFind(); closeCard(); overRow = false; }
    // The reason goes with its question.
    for (const [id,{words}] of reasons) {
      const s = sessionOf(id);
      if (s?.state !== 'needsYou' || wordsOf(s) !== words) reasons.delete(id);
    }
    if (popped) {
      // Regrouped, its thread would show another session on this card.
      const s = state.threads.find(t => t.key === order[0])?.sessions.find(s => s.id === popped.id && s.open);
      if (!s || !asks(s) || wordsOf(s) !== popped.words) fold();
    }
    if (state.here === going?.project) going = null;
    draw(news);
    const needy = new Set(state.threads.filter(t => t.sessions.some(s => s.open && s.state === 'needsYou' && quiet.has(s.id))).map(t => t.project));
    if (needy.size && tucked) shape.land(few,1.16,320);
    else for (const name of needy) if (icons.has(name)) shape.nod(icons.get(name));
  }

  // Swift is silent about the pointer while the button is down. When it speaks again, a pull is over.
  function moved(x,y) {
    shape.drop();
    if (popped) {
      popped.isPointedAt = isIn(shape.goal(),x,y);
      runClock();
    }
    pointer(x,y);
  }
  return {update, pointer: moved, leave: () => moved(-99,-99), drag: shape.drag, drop: shape.drop,
    place(from) { if (shape.start(from)) draw(true); }, tuck, hold: setActing,
    stopTyping: lostKeyboard, actionEnded, deleteEnded, menuEnded, announce, press};
})();
