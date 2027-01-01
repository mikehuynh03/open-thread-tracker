(async () => {
  const failed = [];
  const sent = [];
  let passed = 0;
  window.webkit = { messageHandlers: { tracker: { postMessage: m => sent.push(m) } } };
  addEventListener('error', e => failed.push(`page error: ${e.message}`));
  addEventListener('securitypolicyviolation', e => e.blockedURI.startsWith('tracker') || failed.push(`blocked: ${e.blockedURI}`));

  const check = (name, ok) => ok ? passed++ : failed.push(name);
  const wait = ms => new Promise(done => setTimeout(done, ms));
  // Photos or Find on their way out aren't there for him any more.
  const $$ = selector => [...document.querySelectorAll(selector)].filter(n => !n.closest('.fan[inert],.finder[inert]'));
  const $ = selector => $$(selector)[0];
  const leaving = () => [...document.querySelectorAll('.fan[inert],.finder[inert]')];
  const isShown = target => target?.checkVisibility({ opacityProperty: true, visibilityProperty: true }) ?? false;
  const text = selector => $(selector)?.textContent;
  const last = type => sent.findLast(m => m.type === type);
  const count = type => sent.filter(m => m.type === type).length;
  // What isn't there is nowhere, so its check fails by name.
  const box = target => target?.getBoundingClientRect() ?? new DOMRect(-9,-9);
  const middle = target => [box(target).x + box(target).width / 2, box(target).y + box(target).height / 2];
  const point = target => tracker.pointer(...middle(target));
  const isInHot = target => {
    const [x,y] = middle(target);
    return last('hot').rects.some(r => x >= r.x && x < r.x+r.width && y >= r.y && y < r.y+r.height);
  };
  const session = (id, more = {}) => ({id, open:true, title:'Title '+id, line:'Line '+id, state:'resting', reply:id+'1', ...more});
  const thread = (key, sessions = [session(key)], project = 'garden') => ({key, project, sessions});
  const show = (threads, more = {}) => tracker.update({...sample, threads, ...more});
  const [pond,garden] = sample.projects;
  const [fish,beds,herbs] = sample.threads;
  const names = () => $$('.p').map(b => b.dataset.pj).join(',');
  // What he reads as titles: under a photo, or in large type where there is none.
  const titles = () => $$('.body b,.cover span').filter(n => n.checkVisibility({ visibilityProperty: true })).map(n => n.textContent);
  const end = (type,message=null) => { tracker.hold(false); tracker.actionEnded(last(type)?.action,message); };
  const key = (name,type='keydown',node=document.activeElement) => node.dispatchEvent(new KeyboardEvent(type,{key:name,bubbles:true}));
  const settled = node => Promise.all(node.getAnimations().map(a => a.finished));
  const until = async (ok,ms=4000) => { for (const end=performance.now()+ms; !ok() && performance.now()<end;) await wait(10); };
  // Until the surface has its size and the photos are there. On a busy machine they are at opacity 0 for longer than a moment.
  const arrived = () => until(() => !$$('.shape,.fan,.finder,.note').some(n => n.getAnimations().length));
  const openCard = async (icon=$('.p')) => { point(icon); await wait(140); await arrived(); };
  const leave = async () => { tracker.leave(); await wait(480); await arrived(); };
  // Until the icons are at their places after a tuck. Before that he can't point at one.
  const turned = () => until(() => !$('.turning'));
  // At 1200 px/s, also when the browser is slow.
  const rush = async (x,y) => {
    for (let start=performance.now(), t=0; t<200; t=performance.now()-start) { tracker.pointer(x-1.2*t,y); await wait(10); }
    tracker.leave(); await wait(150);
  };
  const goal = () => window.shape.goal();
  const isAt = (node,rect) => ['x','y','width','height'].every(side => Math.abs(box(node)[side]-rect[side])<.1);
  const notes = () => $$('.note span').map(n => n.textContent).join('|');
  // 12 px under the shape, 8 px apart, on its right edge.
  const hangsUnder = () => $$('.note').map(box).sort((a,b) => a.y-b.y).every((r,i) => Math.abs(r.y-goal().bottom-12-54*i)<.1 && r.right===innerWidth-14 && r.height===46);
  const undo = async () => { await wait(520); $('.undo')?.click(); };
  // How much of the thin bar is left. With Reduce Motion there is none.
  const isOnTime = (start,length) => window.shape.still() ? !$('.time') : Math.abs(getComputedStyle($('.time')).scale.split(' ')[0]-1+(performance.now()-start)/length)<.07;
  const isReachable = node => {
    node.scrollIntoView({block:'nearest'});
    return box(node).top>=64 && box(node).bottom<=goal().bottom && node.contains(document.elementFromPoint(...middle(node))) && isInHot(node) && node.scrollWidth<=node.clientWidth;
  };
  // Real presses, on what lies there.
  const press = (px,py) => document.elementFromPoint(px,py)?.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true,detail:1,clientX:px,clientY:py}));
  const surface = $('.shape'), still = window.shape.still();
  const atRest = () => !document.getAnimations().length;
  // Neither ends a motion nor starts one.
  const leavesMotion = act => { const before = document.getAnimations(); act(); const after = document.getAnimations(); return after.length===before.length && after.every(a => before.includes(a)); };
  const isHot = () => JSON.stringify(last('hot').rects[0])===JSON.stringify(goal());
  const rowWidth = n => 18+40*n+9*(n-1);
  const lefts = () => $$('.p').map(p => box(p).x).join();
  const planted = (...names) => names.map(name => ({...pond,name,letter:name[0].toUpperCase(),tile:'#'+[...name.slice(0,2)+name.at(-1)].map(c => c.charCodeAt().toString(16)).join('')}));
  const threadsOf = projects => projects.map(p => thread(p.name,undefined,p.name));
  const few = $('.few'), ring = $('.ring'), badge = $('.few b');
  const tools = () => [$('.tuck'),$('.find')];
  const ringed = () => isShown(ring) ? $$('.p').find(p => middle(p).every((at,axis) => Math.abs(at-middle(ring)[axis])<.6))?.dataset.pj : null;
  const restOn = async target => { const at = middle(target); tracker.pointer(...at); await wait(600); return at; };
  // A pull of the row by an icon, to where he lets go.
  const pullByIcon = (x,y,letGo=true) => {
    const [clientX,clientY] = middle($('.p'));
    $('.p').dispatchEvent(new MouseEvent('mousedown',{bubbles:true,cancelable:true,detail:1,clientX,clientY}));
    tracker.drag(x,y);
    if (letGo) tracker.drop();
  };
  const isInPage = r => r.x>=0 && r.y>=0 && r.right<=innerWidth && r.bottom<=innerHeight;
  // At any moment of the motion, not only at its end.
  const throughout = look => {
    const moves = document.getAnimations().map(a => [a,a.currentTime]);
    const seen = [0,40,90,160,230].every(ms => { for (const [a] of moves) { a.pause(); a.currentTime = ms; } return look(); });
    for (const [a,was] of moves) { a.currentTime = was; a.play(); }
    return seen;
  };
  const asks = (id,more={}) => session(id,{state:'needsYou',ask:{question:'Water the '+id+'?',answers:['Yes','No']},...more});
  const runs = id => session(id,{state:'running'});
  const isPopped = () => !!$('.fan.popped');
  const clock = () => $('.clock')?.getAnimations().find(a => a.effect.getTiming().duration===8000), pace = () => clock()?.playState;
  const card = () => last('keys')?.card, keys = () => last('keys')?.count;
  // ---- part row
  const waits = (key,project,since) => thread(key,[session(key,{state:'needsYou',since,ask:{question:'Water?',answers:['Yes','No']}})],project);
  show([]);
  check('empty', !isShown(surface) && last('hot').rects.length === 0);
  tracker.update(sample);
  check('first state without motion', atRest() && isShown(surface) && isAt(surface,goal()));
  show([]); tracker.tuck(true); tracker.update(sample);
  check('first state without motion, tucked', atRest() && isShown(few) && isAt(surface,goal()));
  show([]); tracker.tuck(false);
  show([thread('x',[session('x',{open:false})])]);
  check('closed only', !$('.p') && tools().every(isShown) && goal().width===98 && box($('.tuck')).x>=goal().x && box($('.find')).right<=goal().right);
  check('its room', last('room').width===98+14+44 && last('room').height===108);
  tracker.update(sample);
  const icon = $('.p');
  await until(atRest);
  check('open projects A to Z', names() === 'garden,pond');
  check('ring around the current project only', $$('.p[aria-current]').length===1 && ringed()==='garden');
  const fills = node => [...node.querySelectorAll('.tile')].map(tile => tile.querySelector('[fill]').getAttribute('fill')).join();
  check('letter and colours', text('.tile')==='G' && fills(icon)==='#aabbcc' && getComputedStyle($('.tile text')).fill==='rgb(18, 36, 61)' && box($('.tile')).width===40);
  check('dots', icon.querySelector('.dot') && icon.querySelector('.run') && !$('.p:last-of-type .dot') && $$('.run,.dot').length===2);
  const run = box(icon.querySelector('.run'));
  check('blue dot under the icon', run.width===7 && run.x+3.5===middle(icon)[0] && run.y<box(icon).bottom && run.bottom>box(icon).bottom);
  check('labels', icon.ariaLabel==='garden, 2 open, needs you' && $$('.p')[1].ariaLabel==='pond, 1 open');
  check('room', last('room').width===rowWidth(2)+80+14+44 && last('room').height===108);
  check('hot row only', isInHot(icon) && last('hot').rects.length===1 && isHot());
  const rooms = count('room');
  tracker.update(sample);
  check('stable', count('room')===rooms && icon===$('.p'));

  const tiles = $$('.p .tile'), stacked = $$('.few .tile,.few b'), dots = $$('.dot,.run');
  show(sample.threads,{projects:sample.projects.map(p => Object.fromEntries(Object.entries(p).reverse()))});
  check('other key order keeps the row tiles and dots', tiles.every(n => n.isConnected) && dots.every(n => n.isConnected));
  check('other key order keeps the collapsed tiles and badge', stacked.length===3 && stacked.every(n => n.isConnected));
  check('other key order starts no pop', !$('.pop') && atRest());
  const beforeColour = $('.p .tile'), beforeDots = $$('.dot,.run');
  show(sample.threads,{projects:[pond,{...garden,tile:'#336655'}]});
  check('a new colour changes the tile in both places', !beforeColour.isConnected && fills(icon)==='#336655' && fills(few)===pond.tile+',#336655');
  check('a new colour keeps both dots without a pop', beforeDots.every(n => n.isConnected) && !$('.pop') && atRest());
  tracker.update(sample);

  // The row under his pointer, but not an icon.
  const rest = goal(), places = lefts(), onRow = () => tracker.pointer(rest.x+2,35);
  check('only the icons at rest', !tools().some(isShown) && rest.width===rowWidth(2));
  check('hangs at the top right', rest.y===6 && rest.height===58 && rest.right===innerWidth-14 && isAt(surface,rest));
  onRow();
  check('hot as soon as he points', isHot() && goal().width===rest.width+80 && goal().right===rest.right);
  check('grows unless motion is off', window.shape.still() ? isAt(surface,goal()) : box(surface).width<goal().width);
  await wait(30);
  check('a state restarts nothing', leavesMotion(() => tracker.update(structuredClone(sample))));
  let steady = true;
  const look = () => { steady &&= lefts()===places && Math.abs(box(surface).right-innerWidth+14)<.1; return atRest(); };
  await until(look);
  check('nothing moves while he rests on the row', atRest());
  check('tools left of the icons', tools().every(isShown) && isAt(surface,goal()) && box($('.tuck')).x>=goal().x && box($('.tuck')).right<=box($('.find')).x && box($('.find')).right<=box(icon).x);
  tracker.leave();
  check('hot as soon as he leaves', isHot() && goal().width===rest.width);
  await until(look);
  check('nothing moves at rest', atRest());
  check('tools gone', !tools().some(isShown) && isAt(surface,rest));
  check('no icon moved, nor the right edge', steady);
  check('one room for all of it', count('room')===rooms);
  onRow(); tracker.pointer(rest.x-60,35);
  check('a pointer faster than the surface keeps the tools', goal().width===rest.width+80);
  await until(() => $('.tuck').matches('.hover'));
  check('the tool he stops on lights when it is there', $('.tuck').matches('.hover') && isAt(surface,goal()));
  tracker.leave(); await until(atRest);
  let finished = 0;
  onRow(); window.shape.whenDone(() => finished++);
  check('waits for the motion', finished===(window.shape.still() ? 1 : 0));
  await wait(40); tracker.leave(); await until(() => finished);
  check('done once, at the end', finished===1 && isAt(surface,rest));
  window.shape.whenDone(() => finished++);
  check('done at once when nothing moves', finished===2);

  for (const n of [1,2,8]) {
    const row = planted(...['ash','birch','cedar','elm','fir','hazel','larch','maple'].slice(0,n));
    show(threadsOf(row),{projects:row});
    check(n+' icons', $$('.p').length===n && goal().width===rowWidth(n) && goal().right===innerWidth-14 && isAt(surface,goal()) && last('room').width===rowWidth(n)+138);
  }
  const trees = planted('ash','birch','cedar');
  show(threadsOf(trees),{projects:trees,here:'pond'});
  check('ring gone without its project', !isShown(ring) && !$('.p[aria-current]'));
  show(threadsOf(trees),{projects:trees,here:'birch'});
  check('ring back', ringed()==='birch');
  show(threadsOf(trees.slice(0,2)),{projects:trees,here:'birch'});
  check('ring stays on its icon when the row changes', ringed()==='birch');
  show(threadsOf(trees),{projects:trees,here:'birch'});
  check('also when an icon comes', ringed()==='birch');
  show(threadsOf(trees),{projects:trees,here:'ash'});
  check('ring glides unless motion is off', window.shape.still() ? ringed()==='ash' : ringed()!=='ash' && ring.getAnimations().length===1);
  await until(atRest);
  check('ring arrives', ringed()==='ash');

  const red = name => $(`.p[data-pj=${name}] .dot`)?.offsetWidth;
  show([waits('x','ash',30),waits('y','birch',20),waits('z','cedar',10),waits('w','cedar',40)],{projects:trees});
  check('longest wait is larger', red('ash')===11 && red('birch')===11 && red('cedar')===15);
  show([waits('x','ash'),waits('y','birch',20)],{projects:trees});
  check('without a time it is the newest', red('ash')===11 && red('birch')===15);
  show([waits('x','ash'),waits('y','birch')],{projects:trees});
  check('one is larger without any time', red('ash')===15 && red('birch')===11);
  show([waits('x','ash',10),waits('y','birch',20)],{projects:trees});
  await openCard(); $('.ans button').click();
  check('answered does not count', !red('ash') && red('birch')===15);
  await undo();
  check('undone counts again', red('ash')===15 && red('birch')===11);
  await leave();

  tracker.update(sample);
  point($('.p'));
  const held = $('.p'), before = box(held).x;
  const next = {here:'hill',projects:[{...pond,name:'hill'}, garden]};
  show([thread('hi',undefined,'hill'),thread('rest')], next);
  check('held and updates dots', names()==='garden,pond' && box(held).x===before && !$('.dot,.run') && ringed()==='garden');
  tracker.leave();
  await until(atRest);
  check('released', names()==='garden,hill' && ringed()==='hill' && $('.p')===held);
  const long='q'.repeat(60);
  show([thread('q',undefined,long)],{here:long,projects:[{...pond,name:long}]});
  check('long name', $('.p').ariaLabel===long+', 1 open' && goal().width===rowWidth(1));
  const [longX,longY] = middle($('.p'));
  await rush(longX+100,longY);
  check('fast pass over a long name', !$('.fan'));
  show([beds],{here:'pond', projects:[{...garden,icon:testIcon}]});
  await $('.tile image').decode();
  check('icon', !$('.p[aria-current]') && box($('.tile image')).width===40 && text('.tile')==='' && fills($('.p'))==='#aabbcc');
  show([beds],{projects:[{...garden,icon:'missing.svg'}]});
  await until(() => !$('.tile image'));
  check('broken icon', !$('.tile image') && text('.tile')==='G');

  // Tucked: what the collapsed icon shows, back to front.
  const stack = () => fills(few);
  const five = planted('ash','birch','cedar','aspen','hawthorn'), colour = name => five.find(p => p.name===name).tile;
  const colours = (...names) => names.map(colour).join();
  show(threadsOf(five),{projects:five,here:'cedar'});
  const wide = last('room');
  tracker.tuck(true);
  check('Swift tucks without an answer', !last('tuck'));
  check('ring does not hang in the air', getComputedStyle(ring).opacity==='0');
  // The panel holds all of the surface that is still to be seen.
  let whole = true;
  const lookAtRoom = () => { whole &&= last('room').width==null || last('room').width>=innerWidth-box(surface).x; return atRest() && last('room').width!=null; };
  lookAtRoom(); await wait(30); lookAtRoom();
  check('a state restarts nothing while it shrinks', leavesMotion(() => show(threadsOf(five),{projects:five,here:'cedar'})));
  await until(lookAtRoom);
  check('room until the surface is small', whole);
  tracker.tuck(false); await until(lookAtRoom);
  check('room of the row again', whole && last('room').width===wide.width);
  tracker.tuck(true); await until(lookAtRoom,60);
  tracker.tuck(false); await until(lookAtRoom,60);
  tracker.tuck(true); await until(lookAtRoom);
  check('room holds when he changes his mind twice', whole && last('room').width===56+14+44);
  check('nothing moves when tucked', atRest());
  const outline = $('#outline'), isInside = at => outline.isPointInFill(new DOMPoint(at,at));
  check('superellipse', isInside(37.1) && !isInside(37.4) && $('.ground use').getAttribute('href')==='#outline');
  check('collapsed icon', goal().width===56 && goal().height===56 && goal().right===innerWidth-14 && goal().y===6 && isAt(surface,goal()) && isAt(few,goal()) && isShown(few));
  check('nothing else of the row', $$('.p,.tuck,.find,.ring').every(n => !isShown(n) && getComputedStyle(n).visibility==='hidden') && getComputedStyle(surface,'::before').opacity==='0' && $$('.shape button').filter(isShown).length===1);
  check('its room', last('room').width===56+14+44 && last('room').height===6+56+44 && last('hot').rects.length===1 && isHot());
  check('three tiles, here in front', stack()===colours('ash','aspen','cedar') && few.querySelectorAll('.tile text').length===1 && few.querySelector('g:last-of-type .tile text').textContent==='C');
  check('nobody waits', !isShown(badge) && few.ariaLabel==='Show the row');
  show(threadsOf(five),{projects:five,here:'pond'});
  check('first in front', stack()===colours('aspen','birch','ash'));
  show(threadsOf(five.slice(0,2)),{projects:five,here:'birch'});
  check('two tiles', stack()===colours('ash','birch'));
  check('nothing moves when projects leave while tucked', atRest());
  show(threadsOf(five),{projects:five,here:'birch'});
  check('nor when they come', atRest());
  show(threadsOf(five.slice(0,1)),{projects:five});
  check('one tile', stack()===colours('ash'));
  show([thread('x',[session('x',{open:false})])]);
  check('empty graphite icon', stack()==='' && isShown(few) && last('hot').rects.length===1);
  show([]);
  check('nothing without threads', !isShown(surface) && !last('hot').rects.length);
  show([...threadsOf(five),waits('x','birch',20),waits('y','hawthorn',10)],{projects:five,here:'cedar'});
  check('longest wait in front', stack()===colours('ash','aspen','hawthorn'));
  check('badge', isShown(badge) && badge.textContent==='2' && few.ariaLabel==='Show the row, 2 need you');
  const corner = box(badge);
  check('badge on the corner', corner.height===23 && corner.right===goal().right+6 && corner.y===goal().y-6 && getComputedStyle(badge).fontSize==='14px');
  show([waits('x','ash',20)],{projects:five});
  check('one needs him', badge.textContent==='1' && few.ariaLabel==='Show the row, 1 needs you');
  show(Array.from({length:100},(_,i)=>waits('x'+i,'ash',i)),{projects:five});
  check('more than 99', badge.textContent==='99+' && few.ariaLabel==='Show the row, 100 need you' && box(badge).right===goal().right+6);
  check('no chevron, no dot', !few.querySelector('i,.dot') && few.querySelectorAll(':scope > svg').length===2);
  await until(atRest);
  few.click();
  check('a click opens the row again', !last('tuck').on && count('tuck')===1 && goal().width===rowWidth(1) && last('room').width===rowWidth(1)+138);
  $('.tuck').click();
  check('no second click for a moment', count('tuck')===1);
  await until(atRest);
  check('row is back', isAt(surface,goal()) && isShown($('.p')) && !isShown(few) && getComputedStyle(surface,'::before').opacity==='1');
  await wait(510);
  $('.tuck').click(); few.click();
  check('tucked', last('tuck').on && count('tuck')===2 && goal().width===56);
  tracker.tuck(false);
  check('Swift brings it back', count('tuck')===2 && goal().width===rowWidth(1));

  // A twitch at the click, while the icons fly out from under his pointer, and then stillness.
  const hedge = planted('ash','birch','cedar','fir','larch','maple');
  for (const n of [3,6]) {
    const row = hedge.slice(0,n), landing = row.at(-1).name, spotX = innerWidth-14-48;
    show(threadsOf(row),{projects:row});
    tracker.tuck(true); await until(atRest); await wait(510);
    few.click();
    const flying = document.getAnimations();
    const isPassing = () => ![undefined,landing].includes(document.elementFromPoint(spotX,35)?.closest('.p')?.dataset.pj);
    for (const motion of flying) motion.pause();
    for (let ms=0; ms<200 && !isPassing(); ms+=5) for (const motion of flying) motion.currentTime = ms;
    check('another icon flies by, of '+n, isPassing() || window.shape.still());
    tracker.pointer(spotX,35); await wait(150);
    check('no icon lights or opens as it flies by, of '+n, $$('.p.hover,.p[aria-expanded=true]').every(p => p.dataset.pj===landing));
    for (const motion of flying) motion.play();
    await until(() => $('.fan'));
    check('the one that lands there does, of '+n, $('.p[aria-expanded=true]')?.dataset.pj===landing && $('.p.hover')?.dataset.pj===landing);
    await leave();
  }
  await openCard();
  tracker.tuck(true); await until(atRest);
  tracker.tuck(false); await until(atRest); await wait(150);
  check('where the pointer was before opens nothing', !$('.fan'));
  tracker.leave();

  show(threadsOf(hedge.slice(0,2)),{projects:hedge});
  tracker.pointer(goal().x+2,35); await until(atRest);
  show(threadsOf(hedge),{projects:hedge});
  const heldRow = $$('.p').length;
  tracker.leave();
  let covered = true;
  await until(() => { covered &&= $$('.p').every(p => box(p).x>=box(surface).x); return atRest(); });
  check('icons that came meanwhile never stick out', heldRow===2 && $$('.p').length===6 && covered);

  show(sample.threads,{problem:"Can't read Orca"});
  const said = $('.problem');
  point($('.p')); $('.p').click(); await wait(140);
  check('grey', $('.shape.grey') && getComputedStyle($('.icons')).filter==='grayscale(1)' && text('.shape').includes("Can't read Orca") && !$('.dot,.run,.fan') && !last('open'));
  check('says it inside, without tools', isShown(said) && box(said).x>=goal().x && box(said).right<=box($('.p')).x && said.scrollWidth<=said.clientWidth && isAt(surface,goal()) && !tools().some(isShown) && !isShown(ring));
  tracker.leave();
  tracker.update(sample);
  check('and it passes', !isShown(said) && !$('.grey') && goal().width===rowWidth(2) && isAt(surface,goal()));
  const asking = thread('sow',[session('oak',{state:'needsYou',ask:{question:'Water?',answers:[]}}),session('elm')]);
  const four = [thread('rest'),herbs,asking,beds];
  const others = Object.entries({birch:'#336655',cedar:'#884422',fir:'#225588'}).map(([name,colour])=>({...pond,name,colour}));
  show([...four,...others.map(p=>thread(p.name,undefined,p.name))],{projects:[garden,...others]});
  const tree = $('.p[data-pj=garden]'), [x,y] = middle(tree);
  await rush(x+84,y);
  check('fast pass', !$('.fan'));
  const fir = $('.p[data-pj=fir]');
  point(fir);
  check('icon lights at once', fir.matches('.hover') && !$('.fan') && $$('.p.hover').length===1);
  for (let i=0;i<13;i++) { tracker.pointer(x-13+2*i,y); await wait(10); }
  check('opens while the pointer still moves on the icon', !!$('.fan'));
  const grown = () => Math.abs(box(tree.querySelector('.tile')).width-42.8)<.1;
  await until(grown);
  check('icon grows, its place does not', grown() && box(tree).width===40);
  await leave();

  const rowOnly = goal();
  const items = () => $$('.item').map(n => n.dataset.thread).join(), opacity = node => node && +getComputedStyle(node).opacity;
  const paints = () => [...document.querySelectorAll('.paint')], drift = node => new DOMMatrix(getComputedStyle(node).transform).m41;
  // What is to be seen at one moment of a motion.
  const freeze = (motion,ms,look) => { motion.pause(); motion.currentTime = ms; const seen = look(); motion.play(); return seen; };
  // A state in mid-motion: the same motions go on, and no node is another one.
  const isIgnored = () => {
    const watcher = new MutationObserver(() => {});
    watcher.observe(surface,{subtree:true,childList:true,characterData:true});
    return leavesMotion(() => show(structuredClone([...four,...others.map(p=>thread(p.name,undefined,p.name))]),{projects:structuredClone([garden,...others])})) && !watcher.takeRecords().length;
  };
  // Until the photos are there and nothing moves: do the icons and the right edge stay?
  const staysPut = async () => {
    const before = lefts();
    let ok = true;
    await until(() => { ok &&= lefts()===before && Math.abs(box(surface).right-innerWidth+14)<.1; return $('.fan') && atRest(); });
    return ok;
  };
  point(tree); await wait(70);
  check('dwell', !$('.fan'));
  await wait(65);
  check('opens after 100ms', !!$('.fan'));
  const fan = $('.fan'), sizing = surface.getAnimations();
  check('has its size 260ms after that at the latest', still ? isAt(surface,goal()) : sizing.length===2 && sizing.every(a => a.effect.getComputedTiming().endTime<=260));
  const paint = paints()[0], covers = (px,py) => document.elementsFromPoint(px,py).includes(paint);
  check('the colour starts at his icon', freeze(paint.getAnimations()[0],0,() => covers(x,y) && covers(x-49,y)===still));
  check('with Reduce Motion it only fades', !still || document.getAnimations().every(a => a.effect.getKeyframes().every(k => !['transform','clipPath','scale','width','height'].some(name => name in k))));
  check('full room and hot at once', last('room').width==null && isHot() && isInHot(tree) && isInHot($('.hit')));
  check('a state restarts nothing while it unfolds', isIgnored());
  const put = staysPut();
  await wait(110);
  check('opaque in 250ms', opacity(fan)===1);
  check('no icon moves while it unfolds, nor the right edge', await put);
  check('unfolded', isAt(surface,goal()) && goal().right===innerWidth-14 && goal().y===6 && goal().height===58+fan.offsetHeight && fan.offsetHeight>200);
  check('nothing moves then', atRest());
  check('in its colours', getComputedStyle(fan).color==='rgb(18, 36, 61)' && paint.style.getPropertyValue('--c')==='#8fb4e8' && paints().length===1);
  check('priority and use order, two of them', items()==='sow,beds');
  const more = $('.name .more');
  check('the others behind +2', isShown(more) && more.textContent==='+2' && more.ariaLabel==='2 more in garden' && more.title===more.ariaLabel && text('.name span')==='garden');
  check('older question', titles()[0]==='Title oak' && text('.q')==='Water?');
  check('two photos wide', goal().width===516 && $$('.photo').every(n => n.offsetWidth===239 && Math.abs(n.offsetHeight-149)<=1));
  const [tx,ty] = middle($('.photo'));
  for(let i=1;i<=30;i++) { tracker.pointer(x+(tx-x)*i/30,y+(ty-y)*i/30); await wait(16); }
  check('diagonal past icons', $('.fan')===fan && items()==='sow,beds');
  tracker.pointer(goal().x-7,ty); await wait(200); tracker.pointer(tx,goal().bottom+7); await wait(200);
  check('8 px around it are still inside', isShown(fan));
  tracker.pointer(goal().x-9,ty); await wait(300);
  check('grace', isShown(fan));
  await until(() => fan.inert);
  check('folds, still in sight', fan.isConnected && fan.getAnimations().length===1 && goal().width===rowOnly.width && goal().height===58);
  check('on its way out it is off the hot places', last('hot').rects.length===1 && isHot() && !document.elementFromPoint(tx,ty)?.closest('.fan'));
  check('full room until it has folded', still ? last('room').height===108 : last('room').width==null);
  check('a state restarts nothing while it folds', isIgnored());
  const early = count('open');
  fan.querySelector('.hit').click();
  check('no click on its way out', count('open')===early);
  let roomy = true;
  await until(() => { roomy &&= last('room').width==null || box(surface).height<59; return atRest() && last('room').width!=null; });
  check('closed, small room', roomy && !fan.isConnected && !paints().length && isAt(surface,goal()) && last('room').height===108 && !isShown($('.name')));

  // He throws the pointer at a photo and stops there before the surface has come that far.
  point(tree); await until(() => $('.fan'));
  const [px,py] = [goal().x+60,goal().y+160];
  check('not there yet', still || !document.elementFromPoint(px,py)?.closest('.shape'));
  tracker.pointer(px,py); await wait(700);
  const isLit = () => isShown($('.fan')) && $('.item').matches('.hover') && $('.hit').matches('.hover');
  check('stays open, and the photo under him lights', isLit());
  await leave();
  point(tree); await until(() => $('.fan'));
  const slow = surface.getAnimations();
  for (const motion of slow) motion.pause();
  tracker.pointer(px,py); await wait(400);
  check('also when the surface takes longer than the grace', isShown($('.fan')));
  for (const motion of slow) motion.play();
  await until(isLit);
  check('and it lights then', isLit());
  await leave();

  const cedar = $('.p[data-pj=cedar]'), [fx,fy] = middle(fir), [cx1,cy1] = middle(cedar);
  point(tree); await until(() => $('.fan')); await until(atRest);
  const first = $('.fan');
  // Between two projects it is never only the row, and there is never a hole in the colour.
  let isWhole = true;
  const isCovered = () => box(surface).height>200 && opacity(surface)===1 && paints().some(p => opacity(p)===1 && !p.getAnimations().length);
  const watch = async ms => { for (const end=performance.now()+ms; performance.now()<end;) { await new Promise(requestAnimationFrame); isWhole &&= isCovered(); } };
  tracker.pointer(x-10,y); tracker.pointer(fx,fy);
  check('along the row the photos follow at once', titles()[0]==='Title fir' && fir.ariaExpanded==='true' && tree.ariaExpanded==='false');
  check('the new ones come from there', freeze($('.fan').getAnimations()[0],0,() => drift($('.fan')))===(still ? 0 : -44));
  check('a state restarts nothing on the way', isIgnored());
  check('the old ones go the other way', first.isConnected && first.inert && freeze(first.getAnimations()[0],still ? 90 : 120,() => still ? drift(first)===0 : drift(first)>20));
  await watch(37);
  tracker.pointer(cx1,cy1); await watch(150);
  check('Orca never shows through', isWhole);
  check('switched in 120ms', titles()[0]==='Title cedar' && opacity($('.fan'))===1);
  const putToo = staysPut();
  for (let i=0; i<100 && !atRest(); i++) await watch(20);
  check('the surface stays on the way', isWhole && await putToo && isAt(surface,goal()));
  check('old photos and colours gone, the new colour stays', !leaving().length && !first.isConnected && paints().length===1 && paints()[0].style.getPropertyValue('--c')==='#884422');
  tracker.pointer(fx,fy);
  check('back the other way', freeze($('.fan').getAnimations()[0],0,() => drift($('.fan')))===(still ? 0 : 44));
  // He changes his mind while the photos still come.
  const coming = $('.fan'), entry = coming.getAnimations()[0], whereabouts = () => [drift(coming),opacity(coming)].map(n => n.toFixed(2)).join();
  entry.pause(); entry.currentTime = 8;
  const was = whereabouts();
  tracker.pointer(cx1,cy1);
  check('photos sent away on their way in start from where they are', coming.inert && opacity(coming)<1 && freeze(coming.getAnimations().at(-1),0,whereabouts)===was);
  entry.play();
  await until(atRest);
  // One photo here and one there: the surface has its size already, but the photos still slide.
  tracker.pointer(fx,fy);
  const sliding = $('.fan').getAnimations()[0], [sx,sy] = [goal().x+16,goal().y+160];
  sliding.pause(); sliding.currentTime = 0;
  tracker.pointer(sx,sy);
  check('no new size, and no photo there yet', !surface.getAnimations().length && (still || !$('.item.hover')));
  sliding.play();
  await until(() => $('.item.hover'));
  check('the photo that slides under his pointer lights', !!$('.item.hover') && $('.hit').matches('.hover'));
  tracker.pointer(fx,fy);
  // A little downwards. Right of the last icon there is no photo to head for, left of it there is.
  tracker.pointer(x,y+8);
  check('no photo in that direction, so they follow', titles()[0]==='Title oak');
  tracker.pointer(fx,fy); tracker.pointer(x,y); tracker.pointer(fx,fy+8);
  check('towards a photo they wait', titles()[0]==='Title oak');
  await leave();
  // On the way to a photo, but he stops on an icon.
  point(tree); await wait(250);
  const part = (fx-x)/(tx-x);
  for (let i=1;i<=10;i++) tracker.pointer(x+(tx-x)*part*i/10,y+(ty-y)*part*i/10);
  check('on the way down the photos stay', titles()[0]==='Title oak');
  await wait(140);
  check('until he stops on another icon', titles()[0]==='Title fir');
  await arrived();
  check('one photo', $$('.item').length===1 && $('.photo').offsetWidth===310 && goal().width===334);
  // Where the one line with the name is, and that the photos begin right after it.
  const isTitled = name => isShown($('.name')) && text('.name span')===name && box($('.name')).y===goal().y+58 && box($('.name')).bottom===box($('.fan')).y && box($('.name span')).x===goal().x+17 && goal().height===90+$('.fan').offsetHeight;
  check('its name in large type right under the icons', isTitled('fir') && getComputedStyle($('.name')).fontSize==='20px' && getComputedStyle($('.name')).color==='rgb(255, 255, 255)' && !isShown($('.more')));
  tracker.leave(); await until(() => !$('.fan'));
  const named = $('.name'), fades = named.getAnimations().find(a => a.transitionProperty==='opacity');
  check('it fades with the photos, and takes no click then', !!fades && getComputedStyle(named).pointerEvents==='none' && leaving().length===1);
  await arrived(); await until(() => !named.getAnimations().length);
  check('and is gone', !isShown(named));

  // The first session of another project comes while he looks at one.
  show([thread('one')]); await openCard();
  show([thread('one'),fish]);
  const alone = $$('.p').length;
  tracker.leave(); await until(() => !$('.fan'));
  check('the icon that came is covered at once, the fold still glides', alone===1 && $$('.p').length===2 && $$('.p').every(p => box(p).x>=box(surface).x) && box(surface).width===goal().width && goal().height===58 && (still || box(surface).height>58));
  await until(atRest);

  // The last project of the row.
  const unfold =async (threads,more) => { show(threads,more); await openCard($$('.p').at(-1)); await until(atRest); };
  await unfold([thread('one'),thread('two')]);
  check('two photos, the name in the row', $$('.item').length===2 && isShown($('.name')) && !isShown(more) && box($('.name')).y===goal().y && box($('.name')).height===58 && getComputedStyle($('.name')).fontSize==='15px' && getComputedStyle($('.name')).color==='rgb(255, 255, 255)' && goal().height===58+$('.fan').offsetHeight);
  await leave();
  await unfold([thread('one'),thread('two'),thread('three')]);
  check('one more', $$('.item').length===2 && more.textContent==='+1' && more.ariaLabel==='1 more in garden');
  await leave();
  await unfold([thread('one')]);
  check('in the ink of its project', isTitled('garden') && getComputedStyle($('.name')).color==='rgb(18, 36, 61)');
  await leave();
  const [endless] = planted('m'.repeat(60));
  await unfold(threadsOf([endless]),{projects:[endless]});
  check('a long one ends in the shape, which gets no wider', isTitled(endless.name) && box($('.name span')).right===goal().right-17 && goal().width===334);
  await leave();
  const isInARow = nodes => nodes.every((n,i) => isShown(n) && (!i || box(nodes[i-1]).right<=box(n).x));
  const eight = planted('ash','birch','cedar','elm','fir','hazel','larch','m'.repeat(40)), longest = eight.at(-1).name;
  show([...threadsOf(eight),thread('b',undefined,longest),thread('c',undefined,longest)],{projects:eight});
  const eightLefts = lefts();
  point($('.p[data-pj=larch]'));
  check('none of eight icons moves while one photo unfolds', await staysPut() && lefts()===eightLefts);
  tracker.pointer(middle($$('.p').at(-1))[0],35);
  check('nor on the way to two', text('.name span')===longest && await staysPut() && lefts()===eightLefts);
  check('name, +1, tools and icons side by side', box($('.name span')).x===goal().x+21 && box($('.name span')).width>60 && isInARow([$('.name span'),more,...tools(),...$$('.p')]) && box($$('.p').at(-1)).right===innerWidth-14-9);
  check('as wide as the row then, filled by the photos', goal().width===rowWidth(8)-18+122+158 && isAt(surface,goal()) && box($('.item')).x===goal().x+12 && $$('.photo').every(n => Math.abs(n.offsetWidth-(goal().width-38)/2)<=.5));
  await leave();
  const wood = planted(...[...'abcdefghijklmn'].map(letter => letter+'oak'));
  await unfold(threadsOf(wood),{projects:wood});
  check('a photo is at most 320 high', goal().width===rowWidth(14)+80 && $('.photo').offsetHeight===320 && $('.photo').offsetWidth===goal().width-24);
  await leave();

  const question='Plant this tree? '.repeat(18).slice(0,300);
  const long300 = () => [thread('oak',[session('oak',{picture:'missing.jpg',state:'needsYou',ask:{question,answers:[]}})])];
  await unfold(long300());
  await until(() => $('.cover')); await arrived();
  check('broken photo', text('.cover i')==='G' && titles().join()==='Title oak' && isAt(surface,goal()) && goal().height===90+$('.fan').offsetHeight);
  const asked = $('.q');
  check('the question under the words, five lines of it', asked.textContent===question && box(asked).y>=box($('.body')).bottom && asked.clientHeight===Math.round(5*1.27*17) && asked.scrollHeight>asked.clientHeight && getComputedStyle(asked).overflowY==='auto');
  asked.scrollTop = 30; show(long300());
  check('a state leaves it where he scrolled', $('.q').scrollTop===30);
  await leave();
  await unfold([thread('seed',[session('seed',{state:'needsYou',atMenu:true,title:'A long title '.repeat(20)})]),thread('pot',[session('pot',{picture:testIcon})])],{projects:[{...garden,icon:testIcon}]});
  check('menu', text('.q')==='Waiting at a menu' && !$('.ans button'));
  check('no picture', $('.cover img').naturalWidth && opacity($('.cover i'))<.2 && getComputedStyle($('.cover span')).fontSize==='22px');
  check('never more than four lines', box($('.cover span')).height>96 && box($('.cover span')).height<98 && box($('.cover span')).bottom<box($('.photo')).bottom);
  check('a photo has its title below', $$('.item')[1].querySelector('.photo > img') && titles()[1]==='Title pot');
  await leave();

  // Only what a decision needs. What a session is busy with isn't that.
  const reads = () => [...$('.item').querySelectorAll('p,b')].filter(isShown).map(n => n.textContent).join('|');
  const wordy = 'A title that is much longer than a photo is wide';
  const busy = {title:wordy,line:'Running the tests',picture:testIcon};
  await unfold([thread('x',[session('x',{...busy,state:'running'})]),thread('y')]);
  check('nothing to decide: where it runs and its title',reads()==='in Orca|'+wordy && box($('.body b')).height>30);
  const hits = x => document.elementFromPoint(x,35)?.closest('.p');
  check('no dead space beside an icon',hits(box($('.p')).right+3)===$('.p') && hits(box($('.p')).x-3)===$('.p'));
  show([thread('x',[session('x',{...busy,state:'needsYou',ask:{question:'Water?',answers:['Yes','No']}})]),thread('y')]);
  const title = $('.body b'), size = node => parseFloat(getComputedStyle(node).fontSize);
  check('something to decide: the question too',reads()==='in Orca|'+wordy+'|Water?');
  check('its title steps back to one line',box(title).height<25 && title.scrollWidth>title.clientWidth && size($('.q'))>size(title) && getComputedStyle(title).textOverflow==='ellipsis');
  check('answers are easy to hit',$$('.ans button').length===2 && $$('.ans button').every(b => box(b).height===44));
  await leave();

  const sow = async () => {
    const news = () => show([thread('sow',[session('oak',{state:'needsYou',ask:{question:'Water?',answers:['Yes','No']}})])]);
    news(); point($('.p')); await until(() => $('.fan')); await wait(50);
    news(); await until(atRest);
  };
  await sow();
  const [cloudX,cloudY] = middle($('.photo'));
  press(cloudX,cloudY); press(cloudX,cloudY);
  check('a click on the photo opens once, also after a state in mid-motion', count('open')===1 && last('open').id==='oak');
  end('open'); await leave(); await sow();
  press(...middle($('.body')));
  check('on the words too', count('open')===2);
  end('open'); await leave(); await sow();
  const [yes,no] = $$('.ans button').map(box), quiz = box($('.q'));
  press(yes.right+4,yes.y+19); press(yes.x+9,quiz.bottom+6); press(no.right+20,no.y+19); press(quiz.x+9,quiz.y+9);
  check('between question and answers nothing', count('open')===2 && !$('.undo') && no.x-yes.right===8);
  await wait(520); await leave();

  // News that needs another size, in the middle of a motion and at rest.
  const grows = more => show([thread('one',[session('one',more)])]), withQuestion = question => ({state:'needsYou',ask:{question,answers:['Yes','No']}});
  grows(); point($('.p')); await until(() => $('.fan'));
  const unfolding = surface.getAnimations();
  for (const motion of unfolding) { motion.pause(); motion.currentTime = 60; }
  const midway = box(surface);
  grows(withQuestion('Water?'));
  const onward = box(surface), towards = surface.getAnimations();
  check('news in mid-motion changes where it goes, not at once', still ? isAt(surface,goal()) : unfolding.length===2 && towards.length===2 && goal().height>midway.height+60 && ['width','height'].every(side => Math.abs(onward[side]-midway[side])<1));
  for (const motion of towards) motion.play();
  await until(atRest);
  check('and it gets there', isAt(surface,goal()) && isShown($('.ans button')));
  grows(withQuestion('Water? '.repeat(20)));
  check('at rest it has the new size at once', isAt(surface,goal()) && atRest() && goal().height>midway.height+100);
  await leave();

  const copy = () => document.querySelector('body > .photo');
  const opens = count('open');
  show(four); await openCard();
  const spot=box($('.photo')).x;
  show([thread('new'),herbs,thread('sow',[session('ash')])]);
  check('held photos', items()==='sow,beds' && box($('.photo')).x===spot && titles()[0]==='Title ash');
  const gone=$('.item[data-thread=beds]');
  gone.querySelector('.hit').click(); $('.hit').click();
  check('gone inert, changed spot guarded', opacity(gone)<1 && gone.inert && count('open')===opens);
  await wait(520);
  const twice = $('.hit');
  twice.click(); twice.click();
  check('one open', count('open')===opens+1 && last('open').id==='ash');
  end('open','Could not open');
  $('.p').click();
  check('fast completion still only opens once',count('open')===opens+1);
  check('the shape is gone, the message hangs under it', !$('.fan') && !$('.error') && notes()==='Could not open');
  tracker.tuck(true); await wait(4700);
  check('failure visible tucked', isShown($('.note')) && notes()==='Could not open' && hangsUnder());
  await wait(450);
  check('note gone', !$('.note'));
  tracker.tuck(false); await turned(); await openCard();
  check('next opening', items()==='herbs,new');
  await leave();
  show(four); await openCard();
  tracker.hold(true); $('.hit').click(); $('.p').click(); tracker.hold(false);
  check('acting: no open, no flight, the shape stays', count('open')===opens+1 && isShown($('.fan')) && !copy() && !$$('.p').some(p => p.getAnimations().length));
  $('.hit').click();
  check('open older question', last('open').id==='oak');
  end('open'); await leave(); await openCard();
  $('.p').click();
  check('icon opens first', count('open')===opens+3 && last('open').id==='oak');
  end('open'); await openCard();
  check('stays closed', !isShown($('.fan')));
  const [cx,cy]=middle($('.p'));
  tracker.pointer(cx-18,cy); await wait(200);
  check('also after a small move', !isShown($('.fan')));
  tracker.pointer(cx-25,cy); await openCard();
  check('moves away', isShown($('.fan')));
  await leave();
  show([thread('one'),thread('two')]); await openCard();
  show([thread('two')]); await wait(520);
  $('.p').click();
  check('the first photo is gone, and the icon opens the other', count('open')===opens+4 && last('open').id==='two');
  end('open'); await leave();

  // Going there, from the garden to the pond.
  const lake = () => $('.p[data-pj=pond]'), current = () => $('.p[aria-current]')?.dataset.pj;
  const trip = more => show(structuredClone([thread('one'),fish]),more);
  const visit = async () => { trip(); await openCard(lake()); await until(atRest); };
  await visit();
  const start = box($('.photo')), posts = count('open');
  press(...middle($('.photo')));
  check('open is posted and the shape folds at once', count('open')===posts+1 && last('open').id==='p' && last('open').page===false && !$('.fan') && goal().height===58);
  check('the ring goes along at the click', current()==='pond' && (still ? ringed()==='pond' : ring.getAnimations().length===1));
  const flown = copy(), flight = flown?.getAnimations()[0];
  if (still) check('with Reduce Motion nothing flies or gives', !flown && !lake().getAnimations().length);
  else {
    check('a copy flies into its icon', flight?.effect.getComputedTiming().endTime===330 && freeze(flight,329.9,() => box(flown).width<40 && middle(flown).every((at,axis) => Math.abs(at-middle(lake())[axis])<1)));
    check('from the photo', flown && freeze(flight,0,() => isAt(flown,start) && opacity(flown)===1));
    flight?.pause();
    await until(() => !surface.getAnimations().length && !leaving().length); await wait(550);
    check('full room until it has landed', copy()===flown && last('room').width==null);
    check('a state restarts nothing in the air', leavesMotion(() => trip()) && copy()===flown);
    show([thread('one'),fish,thread('sea',undefined,'sea')],{projects:[...sample.projects,{...pond,name:'sea'}]});
    check('nor does its icon move away', names()==='garden,pond');
    trip();
    flight?.finish(); await flight?.finished;
    const landing = lake().getAnimations()[0];
    check('the copy is gone, the icon gives', !copy() && landing?.effect.getComputedTiming().endTime===300 && freeze(landing,100,() => box(lake()).width>43));
    check('a state restarts nothing while it lands', leavesMotion(() => trip()));
  }
  await until(() => last('room').width!=null); await until(atRest);
  check('then the small room', last('room').height===108 && ringed()==='pond' && !copy());
  tracker.hold(false); trip();
  check('the state from before leaves the ring there', current()==='pond');
  tracker.actionEnded(last('open').action,null); trip();
  check('also after the end', current()==='pond');
  tracker.leave(); trip({here:'pond'}); trip();
  check('until a state named the project', current()==='garden');
  await leave(); trip(); point(lake()); await until(() => $('.fan')); await wait(30);
  $('.hit').click();
  const soon = copy()?.getAnimations()[0];
  soon?.pause(); await until(() => !surface.getAnimations().length && !leaving().length); await wait(60);
  check('also when he clicks while it still unfolds', still ? last('room').width!=null : last('room').width==null && !!copy());
  soon?.play(); await until(() => last('room').width!=null);
  check('and it is small then', last('room').height===108 && !copy());
  end('open'); trip({here:'pond'}); await leave(); await visit();
  $('.hit').click(); tracker.leave(); end('open');
  const ended = performance.now();
  trip(); await wait(3500);
  const before4 = current();
  await until(() => current()==='garden',3000);
  check('or for 4 s', before4==='pond' && current()==='garden' && performance.now()-ended>3950);

  await visit();
  lake().click();
  check('from the icon too, though he still points at the row', current()==='pond' && !$('.fan') && (still || copy()?.textContent.startsWith('Feed fish')));
  end('open','Orca is closed');
  check('refused: a note says why, the ring is back', notes()==='Orca is closed' && current()==='garden' && !$('.fan'));
  await until(atRest);
  check('back for good', ringed()==='garden' && !copy());
  await openCard(lake());
  check('and the shape opens again when he points', isShown($('.fan')) && text('.error')==='Orca is closed' && !$('.note'));
  await leave();

  // Orca is still busy with the pond when he starts to write to the garden.
  const seeds = () => show([thread('seed',[session('seed',{state:'needsYou',ask:{question:'Which ones?',answers:[]}})]),fish]);
  seeds(); await openCard(lake()); $('.hit').click(); seeds();
  await openCard($('.p')); $('.ans .field').click();
  const field = $('.ans input'), typings = count('typing');
  field.value = 'Plenty of beans'; field.dispatchEvent(new Event('input',{bubbles:true}));
  end('open'); seeds(); await wait(400);
  check('success closes nothing and stops no typing', isShown($('.fan')) && $('.ans input')===field && document.activeElement===field && field.value==='Plenty of beans' && count('typing')===typings && last('typing').on);
  $('.hit').click();
  check('the keyboard goes back when the photo has landed', last('open').id==='seed' && last('typing').on===!still);
  await until(() => !last('typing').on);
  check('and not before', !last('typing').on && !copy() && !surface.getAnimations().length);
  end('open'); await leave();

  show([thread('one'),thread('fish',[session('p',{page:'beds'})],'pond')]); await openCard(lake());
  $('.pg').click();
  check('the page button flies too', last('open').id==='p' && last('open').page===true && (still || !!copy()));
  tracker.tuck(true); await wait(0);
  check('nothing hangs in the air when he tucks away', !copy());
  end('open'); await turned();
  tracker.tuck(false); await turned(); await until(atRest);
  const gives = () => !copy() && lake().getAnimations().length===(still ? 0 : 1);
  await wait(520); lake().click();
  check('with the shape closed the icon only gives', last('open').page===false && gives());
  end('open'); await until(atRest); await wait(520);
  $('.find').click(); $('.rw[data-thread=fish]').click();
  check('from Find too', last('open').id==='p' && gives());
  end('open'); await leave(); await until(() => !$('.note'),6000);

  show([thread('one'),thread('fish',[session('p',{page:'beds'})],'pond')]); await openCard(lake());
  $('.pg').click(); end('open',"The page didn't open.");
  const pageFailed = performance.now();
  check('the ring stays where Orca went when only the page failed', current()==='pond' && notes()==="The page didn't open.");
  await until(() => current()==='garden',6000);
  check('for 4 s, also while he points at the row', current()==='garden' && performance.now()-pageFailed>3950);
  await leave();
  show([thread('one')]); await openCard();
  show([thread('one',undefined,'sea')],{projects:[...sample.projects,{...pond,name:'sea'}]});
  const moved = count('open');
  $('.hit').click();
  check('without an icon to fly to the shape folds all the same', count('open')===moved+1 && !$('.p[data-pj=sea]') && !$('.fan') && goal().height===58 && !copy());
  end('open'); await leave();

  // One starts to need him.
  const plot = (more={state:'running'},rest) => show([thread('one'),thread('sow',[session('oak',more)],'pond')],rest);
  const needy = {state:'needsYou',ask:{question:'Water?',answers:['Yes','No']}};
  const isNodding = () => !!$('.bloom') || $$('.p,.few').some(n => n.getAnimations().length);
  plot(); await until(atRest); plot(needy);
  const nodding = lake().getAnimations(), times = document.getAnimations().map(a => a.effect.getComputedTiming());
  check('its icon nods once, with one red ring', still ? atRest() : nodding.length===1 && $$('.bloom').length===1 && $('.bloom').parentNode===lake() && freeze(nodding[0],130,() => getComputedStyle(lake()).rotate!=='none'));
  check('all within 1 s', times.every(t => t.endTime<=1000 && t.iterations===1));
  check('a state restarts nothing while it nods', leavesMotion(() => plot(needy)));
  await until(atRest);
  check('then it is quiet', atRest() && !$('.bloom'));
  plot(needy);
  check('not for one that already needed him', atRest());
  plot(); plot(undefined,{problem:"Can't read Orca"}); plot(needy);
  check('not when Orca can be read again', !isNodding());
  plot(); plot(needy,{problem:"Can't read Orca"});
  check('nor while it can not be read', !isNodding());
  show([]); plot(needy);
  check('not at the first state', !isNodding());
  await openCard(lake()); $('.ans button').click(); plot(needy); await undo(); plot(needy);
  check('not after Undo of an answer', !isNodding());
  await wait(520); $('.bin').click(); show([thread('one')]); await undo(); plot(needy); tracker.deleteEnded(last('delete').action,{}); plot(needy);
  check('nor of a removal', !isNodding());
  await leave(); plot(); await until(atRest); tracker.tuck(true); await until(atRest); plot(needy);
  check('tucked, the collapsed icon gives once', still ? atRest() : few.getAnimations()[0]?.effect.getComputedTiming().endTime===320 && !$('.bloom') && !$$('.p').some(p => p.getAnimations().length));
  await until(atRest);
  tracker.tuck(false); await turned(); show(four); await openCard();
  show(four,{problem:"Can't read Orca"});
  check('problem folds it at once', !isShown($('.fan')) && !surface.getAnimations().length && goal().height===58);
  // ---- part answers
  {
    const question = {state:'needsYou',ask:{question:'Plant it?',answers:['Yes','No']}};
    const pane = canUsePane => show([thread('fern',[session('fern',{...question,canUsePane})])]);
    pane(false); await openCard();
    check('an open-only pane without a label offers Open',text('.ans button')==='Open in Orca');
    pane(true);
    check('pane permission brings back the choices',text('.ans button')==='Yes');
    await leave();
  }
  const asking = (id,answers=['Add it','Wait'],more={}) => thread(id,[session(id,{state:'needsYou',ask:{question:'Plant it?',answers},...more})]);
  const long = asking('a',[],{ask:{question:'Plant it? '.repeat(30),answers:Array.from({length:5},(_,i)=>String(i).repeat(60))}});
  show([long]);
  await openCard();
  check('the shape stays on the screen and scrolls',goal().bottom<=innerHeight-14 && $('.fan').scrollHeight>$('.fan').clientHeight && $('.q').textContent.length===300);
  check('five replies',$$('.ans button').length===5 && getComputedStyle($('.ans button')).backgroundColor==='rgb(18, 36, 61)');
  for (const answer of $$('.ans button')) check('reachable',isReachable(answer));
  await leave();
  for (const [app,answers] of [['Zed',['Add it','Wait']],['Zed',[]],['Visual Studio Code',['Add it']],['',['Add it']]]) {
    show([asking('else',answers,{app})]); await openCard();
    const buttons = $$('.ans button');
    check('in another app it only opens: '+app,text('.q')==='Plant it?' && buttons.map(b => b.textContent).join('|')===(app && 'Open in '+app) && !$('.ans input'));
    if (buttons.length) check('and fits',isReachable(buttons[0]));
    if (buttons.length && answers.length === 2) {
      const before = count('answer');
      await wait(520); buttons[0].click();
      check('it opens that session and answers nothing',last('open').id==='else' && !last('open').page && count('answer')===before);
      end('open');
    }
    await leave();
  }
  // Which app a session is in stands under its picture.
  {
    const fern = (more,others=[]) => show([thread('fern',[...others,session('fern',{picture:testIcon,...more})])]);
    const warp = {app:'Warp',appIcon:testIcon}, needs = {state:'needsYou',ask:{question:'Plant it?',answers:['Add it','Wait']}};
    const words = () => isShown($('.in')) && text('.in'), icon = () => $('.in img'), buttons = () => $$('.ans button').map(b => b.textContent).join('|');
    const loaded = () => until(() => icon()?.naturalWidth), height = () => box($('.item')).height;
    for (const [name,more] of [['resting',{}],['running',{state:'running'}],['stopped',{state:'stopped'}],['needsYou',needs],['at a menu',{state:'needsYou',atMenu:true}]]) {
      fern({...warp,...more}); await openCard(); await loaded();
      check('the app between picture and title: '+name,words()==='in Warp' && $$('.in img').length===1 && icon().naturalWidth && box(icon()).width===22 && box(icon()).height===22
        && box($('.in')).y>=box($('.photo')).bottom && box($('.in')).bottom<=box($('.body b')).y);
      await leave();
    }
    fern({...warp,picture:undefined}); await openCard(); await loaded();
    check('the app under a title on the cover',words()==='in Warp' && icon()?.naturalWidth && isShown($('.cover span')) && box($('.in')).y>=box($('.photo')).bottom);
    await leave();

    fern(); await openCard();
    const inOrca = height();
    check('Orca is named too',words()==='in Orca' && !icon());
    fern({appIcon:testIcon}); await loaded();
    check('with its icon',words()==='in Orca' && $$('.in img').length===1 && icon().naturalWidth);
    fern({app:''});
    check('one that is not known has no words',words()===false && height()<inOrca);
    fern({app:'Warp'});
    check('without an icon only the words',words()==='in Warp' && !icon());
    fern({app:'Warp',appIcon:'missing.png'});
    const tried = !!icon();
    await until(() => !icon());
    check('a broken icon leaves only the words',tried && words()==='in Warp' && !icon());
    fern({app:'Warp',appIcon:'missing.png'});
    check('and is not tried again',words()==='in Warp' && !icon());
    fern(warp); await loaded();
    const nodes = [icon(),$('.in span')];
    fern({...warp,title:'Other title'});
    check('news leaves the app alone',nodes.every(n => n?.isConnected) && $$('.in *').length===2);
    fern();
    check('back in Orca it says so',words()==='in Orca' && !icon() && height()===inOrca);
    await leave();

    fern(needs); await openCard();
    const asked = height();
    fern({...needs,app:'Zed',appIcon:testIcon}); await loaded();
    check('an open card follows into another app',words()==='in Zed' && $$('.in img').length===1 && buttons()==='Open in Zed');
    fern({...needs,...warp});
    check('and into the next one',words()==='in Warp' && $$('.in img').length===1 && buttons()==='Open in Warp');
    fern(needs);
    check('and back to Orca',words()==='in Orca' && !icon() && buttons()==='Add it|Wait' && height()===asked);
    await leave();

    fern({...needs,app:'Visual Studio Code',appIcon:testIcon,ask:{question:'Plant the early peas along the fence today?',answers:[]}}); await openCard(); await loaded();
    check('the longest name, two lines of question and the button fit',words()==='in Visual Studio Code' && $('.q').clientHeight===Math.round(2*1.27*17) && buttons()==='Open in Visual Studio Code' && isReachable($('.ans button')));
    await leave();
  }
  {
    show([long]); await openCard();
    const fan = $('.fan'), fifth = $$('.ans button').at(-1);
    point(fan); fan.scrollTop = 9999;
    // The state can come before the browser tells the page about his scroll.
    show([long]); await wait(80);
    const scrolled = fan.scrollTop;
    press(...middle(fifth));
    check('news just as he scrolls leaves the answer clickable',scrolled>0 && text('.said span')===fifth.textContent);
    await undo(); await leave();
  }
  show([beds,fish]); await openCard();
  const tall = goal().height;
  let clicked = performance.now();
  $('.ans button').click();
  check('waits',!last('answer') && text('.said span')==='Add it' && isShown($('.said svg')) && isShown($('.said .undo')) && text('.undo')==='Undo' && !$('.note'));
  check('answered',!$('.ans button,.dot') && !text('.q'));
  check('the shape gets no lower',goal().height===tall);
  check('the bar runs out in 5 s',isOnTime(clicked,5000));
  $('.undo').click();
  check('the second half of a double click undoes nothing',$$('.undo').length===1);
  await undo();
  check('undo',text('.q')==='Plant it?' && $('.dot') && !isShown($('.said')) && !$('.undo,.note') && goal().height===tall);
  $('.ans button').click();
  check('nor does that of Undo answer again',!$('.undo'));
  await wait(520);
  clicked = performance.now();
  $('.ans button')?.click();
  point($('.hit')); $('.hit').click();
  check('open immediately',last('open')?.id==='a' && !last('answer'));
  end('open'); await arrived();
  const isOneNote = () => notes()==='Sending: Add it' && $$('.undo').length===1 && isShown($('.note .undo')) && isInHot($('.undo')) && hangsUnder() && isOnTime(clicked,5000);
  check('a note as soon as the shape closes',!$('.fan') && isOneNote());
  tracker.leave();
  await openCard($('.p[data-pj=pond]'));
  check('and under the photos of another project',goal().height>200 && isOneNote());
  await openCard($('.p[data-pj=garden]'));
  check('back there it is in the photo again',text('.said span')==='Add it' && $$('.undo').length===1 && isShown($('.said .undo')) && !$('.note') && isOnTime(clicked,5000));
  show([thread('beds',[session('a',{reply:'changed'})]),fish]);
  check('its Undo stays within reach when the reply changes',isShown($('.fan')) && !isShown($('.said')) && isOneNote());
  tracker.tuck(true); await turned(); await arrived();
  check('and under the small shape',goal().height===56 && isOneNote() && last('room').width==null);
  await until(() => last('answer'),5000);
  const sentA=last('answer'), took=performance.now()-clicked;
  check('undo interval',took>4950 && took<5900);
  check('fixed target once',count('answer')===1 && sentA.id==='a' && sentA.ask==='a1' && sentA.target===null && sentA.text==='Add it' && !$('.undo,.time') && notes()==='Sending: Add it');
  end('answer');
  check('sent',notes()==='Sent: Add it' && !$('.undo'));
  await wait(1600);
  check('sent fades',!$('.note') && last('hot').rects.length===1 && last('room').width===56+14+44);
  tracker.tuck(false); await turned();

  const routed = answerTo => asking('oak', ['Add it','Wait'], {app:'T3 Code',agent:'Codex',canUsePane:false,answerTo});
  show([routed('old')]); await openCard();
  check('Codex in T3 has a direct reply target',text('.in')==='Codex in T3 Code' && text('.ans button')==='Add it');
  $('.ans button').click();
  show([routed('fresh')]);
  check('a changed target withdraws the pending answer',!$('.undo') && text('.ans button')==='Add it');
  await wait(540);
  $('.ans button').click(); await until(() => last('answer').id==='oak',6000);
  check('only the new target goes back to Swift',last('answer').target==='fresh');
  check('no Undo once it is on its way',last('answer').id==='oak' && text('.said span')==='Add it' && isShown($('.said')) && !$('.undo,.time,.note'));
  end('answer');
  check('sent, in the same place',text('.said span')==='Sent: Add it' && !$('.note'));
  show([thread('oak',[session('oak',{state:'running',reply:'next',line:'Growing'})])]);
  check('also when the reply is another by then',isShown($('.said')) && text('.said span')==='Sent: Add it' && !$('.note'));
  await wait(1600);
  check('then only its title',!isShown($('.said')) && !text('.q') && titles()[0]==='Title oak');
  await leave();

  show([asking('b'),asking('c')]); await openCard();
  $('.ans button').click(); $('.item:nth-child(2) .ans button').click();
  check('second sends first',count('answer')===3 && last('answer').id==='b' && $$('.undo').length===1 && !!$('.item:nth-child(2) .said .undo'));
  end('answer','Changed');
  check('failure restores',isShown($('.error')) && text('.error')==='Changed' && text('.q')==='Plant it?' && text('.ans button')==='Add it' && !$('.note'));
  await leave();
  check('its message goes along',notes()==='Sending: Add it|Changed' && hangsUnder());
  await undo(); await arrived();
  check('and moves up',notes()==='Changed' && hangsUnder());
  await until(() => !$('.note'),5000);
  check('for 5 s',!$('.note'));
  show([asking('five',['One ','Two ','Three ','Four ','Five '].map(t => t.repeat(9)))]); await openCard();
  const fifth = $$('.ans button').at(-1), lower = goal().bottom;
  fifth.scrollIntoView({block:'nearest'}); point(fifth); fifth.click(); await wait(600);
  check('the last of five answers',goal().bottom===lower && isShown($('.fan')) && isShown($('.said .undo')) && !$('.note'));
  await undo(); await leave();

  show([asking('moved',[])]); await openCard();
  $('.ans button').click();
  show([asking('moved',[],{app:'Zed'})]);
  check('moving to an editor gives the keyboard back',!$('input') && !last('typing').on && text('.ans button')==='Open in Zed');
  await wait(520); $('.bin').click();
  check('the editor card grants no permission to close a pane',last('delete')?.close?.length===0);
  await undo(); tracker.deleteEnded(last('delete').action,{}); await leave();
  show([asking('d',[])]); await openCard();
  check('draft placeholder',!$('input') && text('.ans button')==='Say anything');
  $('.ans button').click();
  const input=$('input');
  check('typing',last('typing').on && document.activeElement===input);
  key('Enter'); key('Enter','keyup'); tracker.leave(); await wait(400);
  check('empty stays',isShown(input) && !$('.undo'));
  point(input);
  input.value='Dig here'; input.dispatchEvent(new Event('input')); input.setSelectionRange(2,2);
  show([asking('d',[],{title:'New title',ask:{answers:[],question:'Plant it?'}})]);
  check('cursor',input===$('input') && input.selectionStart===2 && document.activeElement===input);
  const down = new MouseEvent('mousedown',{bubbles:true,cancelable:true});
  $('.body').dispatchEvent(down);
  check('keep focus',down.defaultPrevented);
  key('Escape'); check('wait for keyup',!$('input') && last('typing').on);
  key('Escape','keyup'); check('release',!last('typing').on);
  await wait(520); $('.ans button').click(); check('restore draft',$('input').value==='Dig here');
  show([asking('d',[],{reply:'next'})]); check('reply changed',!$('input') && !last('typing').on);
  await wait(520);
  $('.ans button').click(); tracker.stopTyping();
  check('lost keyboard',!$('input') && !last('typing').on);
  await wait(520); $('.ans button').click(); key('Enter'); key('Enter','keyup');
  check('typed answer',text('.said span')==='Dig here' && isShown($('.said .undo')) && !last('typing').on);
  await undo(); await wait(520);
  $('.ans button').click(); await wait(520); $('.ans button').click();
  check('send button',!!$('.undo'));
  await undo(); await wait(520); $('.ans button').click();
  show([asking('d',[])],{problem:"Can't read Orca"});
  check('problem gives back keyboard',!$('input,.fan') && !last('typing').on);
  tracker.leave();
  show([asking('d',[])]); await openCard(); $('.ans button').click();
  tracker.tuck(true);
  check('the keyboard stays until the shape has folded',!$('input') && last('typing').on===!window.shape.still());
  await until(() => !last('typing').on);
  check('and goes back then',!last('typing').on && !$('.shape').getAnimations().length);
  tracker.tuck(false); await turned();
  // The line above the title can still take more than one.
  const titled = app => [asking('f',['One','Two'],{app,canUsePane:true,picture:testIcon})];
  show(titled('A long name '.repeat(12)));
  await openCard();
  point($('.ans button'));
  show(titled('Zed'));
  $('.ans button').click();
  check('moving answers guarded',!$('.undo'));
  await leave(); await wait(520);

  // He rests on an answer, and something else slides under him.
  {
    const under = at => document.elementFromPoint(...at)?.closest('button');
    const peas = (app,picture=testIcon) => asking('peas',['Sow the early peas along the fence','Leave them in their paper bag'],{app,canUsePane:true,picture});
    const short = 'Rake', middling = 'Rake the long bed before the rain comes', words = (middling+' ').repeat(5), moss = thread('moss');
    show([peas(middling),moss]); await openCard();
    const [first,second] = $$('.ans button');
    // Without a photo the title goes from below it, and the answers come up by its one line.
    let at = [middle(first)[0],box(first).bottom-5];
    tracker.pointer(...at); await wait(600);
    show([peas(middling,'late.jpg'),moss]);
    const wasFirst = under(at)===first;
    await until(() => $('.item .cover')?.closest('[data-thread=peas]'));
    const slid = under(at);
    press(...at);
    check('a picture that fails late slides the other answer there, and it takes no click',wasFirst && slid===second && !isShown($('.said')));
    await leave();

    const tall = thread('tall',long.sessions), opens = count('open');
    show([peas(short),tall]); await openCard();
    at = await restOn($('.ans button'));
    show([peas(words),tall]);
    const isPhoto = under(at)?.matches('.hit');
    press(...at);
    check('longer words slide the photo there, and it does not open',isPhoto && count('open')===opens);
    if (count('open')>opens) end('open');
    await leave();

    show([peas(short),moss]); await openCard();
    const {height} = goal();
    at = await restOn($('.item[data-thread=moss] .photo'));
    show([peas(words),moss]);
    const isHigher = goal().height>height;
    press(...at);
    check('the photo beside it did not move and takes its click',isHigher && count('open')===opens+1 && last('open').id==='moss');
    if (count('open')>opens) end('open');
    await leave();
  }

  // On a low page an Undo lies further up than what he has scrolled to.
  {
    const heights = Object.getOwnPropertyDescriptor(window,'innerHeight');
    Object.defineProperty(window,'innerHeight',{value:420,configurable:true}); dispatchEvent(new Event('resize'));
    const both = [long,thread('tall',long.sessions.map(s => ({...s,id:'tall'})))];
    show(both); await openCard();
    const fan = $('.fan'), toTheEnd = async () => { point(fan); fan.scrollTop = 9999; await wait(100); };
    const isInSight = () => { const undo = $('.undo'), r = box(undo); return isShown(undo) && r.top>=box(fan).top && r.bottom<=box(fan).bottom && document.elementFromPoint(...middle(undo))===undo; };
    await toTheEnd();
    $$('.item:first-child .ans button').at(-1).click();
    check('the Undo of an answer comes in sight',isShown($('.said')) && isInSight() && !$('.note'));
    await toTheEnd(); const away = fan.scrollTop;
    show(both);
    check('unless he scrolls it away himself',away>0 && fan.scrollTop===away && !isInSight());
    await undo(); await wait(520);
    await toTheEnd(); $('.bin').click();
    check('the Undo of a removal too',isShown($('.lost')) && isInSight() && !$('.note'));
    await undo(); tracker.deleteEnded(last('delete').action,{});
    Object.defineProperty(window,'innerHeight',heights); dispatchEvent(new Event('resize'));
    await leave();
  }
  show([asking('one',undefined,{app:''}),asking('two',undefined,{app:''})]); await openCard();
  check('no gap above a question without other words',box($('.q')).y-box($('.photo')).bottom<=20);
  await leave();
  const read = thread('read',[session('read',{page:'beds'})]), plain = thread('plain');
  const page = name => $(`.item[data-thread=${name}] .pg`);
  show([read,plain]); await openCard();
  const above = box($('.item[data-thread=read] .photo')), spot = box(page('read'));
  check('page button',isShown(page('read')) && !isShown(page('plain')) && page('read').title==='Open with its Lavish page' && page('read').ariaLabel==='Open Title read with its Lavish page');
  check('on the corner of the photo',spot.width===42 && spot.height===42 && spot.right===above.right-5 && spot.bottom===above.bottom-5);
  point(page('read'));
  check('page button lights',page('read').matches('.hover') && isInHot(page('read')));
  const opened = count('open');
  tracker.hold(true); page('read').click(); tracker.hold(false);
  check('page button waits its turn',count('open')===opened);
  const leaf = page('read');
  leaf.click(); leaf.click();
  check('opens with its page once',count('open')===opened+1 && last('open').id==='read' && last('open').page===true);
  end('open',"The page didn't open.");
  check('says that the page failed',notes()==="The page didn't open.");
  await openCard();
  check('also at its photo',text('.item[data-thread=read] .error')==="The page didn't open." && !$('.note'));
  await wait(520);
  $('.item[data-thread=read] .hit').click();
  check('the photo opens only the session',count('open')===opened+2 && last('open').page===false);
  end('open','No'); await openCard(); await wait(520);
  show([thread('read',[session('other',{page:'herbs'})]),plain]);
  page('read').click();
  check('changed photo guards its page button',count('open')===opened+2);
  await wait(520);
  show([thread('read',[session('other')]),plain]);
  check('page button goes with the page',!isShown(page('read')));
  tracker.leave();
  show([read]); $('.find').click(); await arrived();
  check('no page button in Find',isShown($('.rw')) && !$('.finder .pg'));
  $('.find').click();
  await leave();
  {
    const pine = page => thread('pine',[session('pine',{picture:testIcon,page})]);
    show([pine('trees')]); await openCard();
    const at = middle(page('pine')), opens = count('open');
    tracker.pointer(...at); await wait(520);
    show([pine()]);
    const under = document.elementFromPoint(...at)?.closest('button');
    press(...at);
    check('the page goes away and the photo under it takes no click',under?.matches('.hit') && count('open')===opens);
  }
  // ---- part bin
  const oak = thread('oak',[session('old',{open:false}),session('past',{open:false}),session('oak')]);
  const elm = thread('elm',[session('bud'),session('leaf')]);
  const bud = thread('elm',[session('bud')]), fir = thread('fir');
  const photo = key => $(`.item[data-thread="${key}"] .hit`);
  const remove = key => {
    point(photo(key));
    $(`.item[data-thread="${key}"] .bin`).click();
  };
  show([oak,elm,fir]); await openCard();
  const place = box($('.item[data-thread=elm] .photo')), home = box(photo('elm')), put = JSON.stringify(box(photo('oak'))), tall = goal().height;
  const bin = $('.bin');
  check('bins hidden',!$$('.bin').some(isShown));
  bin.focus(); await settled(bin);
  check('bin on focus',isShown(bin));
  bin.blur();
  point(photo('elm'));
  const picture = key => $(`.item[data-thread="${key}"] .photo`), style = key => getComputedStyle(picture(key));
  const shownBin = $('.item[data-thread=elm] .bin');
  check('bin fades in',shownBin.getAnimations().some(a => a.transitionProperty==='opacity'));
  await settled(bin); await settled(shownBin); await settled(picture('elm'));
  check('deeper shadow',style('elm').boxShadow!==style('oak').boxShadow);
  check('scale only with motion',style('elm').scale===(matchMedia('(prefers-reduced-motion:reduce)').matches ? '1' : '1.022'));
  check('only hovered bin',!isShown(bin) && $$('.bin').filter(isShown).length===1);
  const target = box(shownBin);
  check('bin on the photo',target.width===34 && target.height===34 && Math.abs(target.right-place.right+9)<.1 && Math.abs(target.top-place.top-9)<.1 && document.elementFromPoint(...middle(shownBin)).closest('.bin')===shownBin);
  remove('elm');
  const leaf = last('delete'), since = performance.now();
  const lost = key => $(`.item[data-thread="${key}"] .lost`), isPut = () => JSON.stringify(box(photo('oak')))===put;
  check('only shown session',leaf.ids.join()==='leaf' && !leaf.asked.length && titles().join()==='Title oak');
  check('Removed in the place of the photo',isShown(lost('elm')) && lost('elm').textContent==='RemovedUndo' && isAt(lost('elm'),place) && !$('.note') && !isShown(photo('elm')));
  check('the other photo stays where it is',isPut() && goal().height===tall && text('.name .more')==='+1');
  check('the bar runs out in 8 s',isOnTime(since,8000));
  show([oak,bud,fir]);
  check('also when the thread has another open session',isShown(lost('elm')) && isPut());
  press(...middle($('.undo')));
  check('the second half of a double click on the bin undoes nothing',!last('undo'));
  await wait(520);
  const [ux,uy] = middle($('.undo'));
  press(ux,uy);
  check('undo leaf',last('undo')?.action===leaf.action && !$('.undo') && isShown(lost('elm')) && isShown($('.fan')));
  show([oak,elm,fir]);
  check('the photo is back where it was',titles().join()==='Title oak,Title leaf' && isAt(photo('elm'),home) && isPut() && !isShown(lost('elm')));
  press(ux,uy);
  check('a double click on Undo opens nothing',!last('open'));
  tracker.deleteEnded(leaf.action,{});
  check('restored leaf',titles().includes('Title leaf') && !$('.note'));
  await wait(520);
  remove('elm');
  show([oak,bud,fir]);
  tracker.deleteEnded(last('delete').action,{});
  check('after the end its next session is there',titles().join()==='Title oak,Title bud' && !$('.undo,.note') && !isShown(lost('elm')));
  photo('elm').click();
  check('new session guarded',!last('open'));
  await wait(520);
  remove('oak');
  const whole = last('delete');
  check('includes closed sessions',whole.ids.slice().sort().join()==='oak,old,past' && !whole.asked.length);
  show([bud,fir]);
  tracker.deleteEnded(whole.action,{});
  check('after the end only Removed is left',isShown(lost('oak')) && lost('oak').textContent==='Removed' && !$('.note') && titles().join()==='Title bud' && isAt(photo('elm'),home));
  remove('elm');
  show([fir]);
  check('open while Undo is there',isShown($('.fan')) && isShown($('.undo')));
  tracker.deleteEnded(last('delete').action,{});
  check('closes when only removed ones are left',!$('.fan') && goal().height===58);
  tracker.leave(); await arrived(); await openCard();
  check('the next one after that',titles().join()==='Title fir');
  await leave();

  // Two notes, and an open shape that needs the whole height.
  const ash = thread('ash'), birch = thread('birch');
  show([ash,birch]); await openCard();
  remove('ash'); const first = last('delete');
  remove('birch'); const second = last('delete');
  show([fir]);
  check('two in their places',$$('.undo').length===2 && !$('.note') && isShown($('.fan')));
  await leave();
  check('two notes',notes()==='Removed “Title ash”|Removed “Title birch”' && $$('.undo').length===2 && $$('.note .undo').every(isInHot) && hangsUnder() && first.action!==second.action);
  show([thread('fir',[session('fir',{state:'needsYou',ask:{question:'Plant it? '.repeat(30),answers:Array.from({length:5},(_,i)=>String(i).repeat(60))}})])]);
  await openCard();
  const isClear = () => $$('.undo').every(n => isInHot(n) && box(n).bottom<=innerHeight && box(n).top>=goal().bottom+12 && document.elementFromPoint(...middle(n))===n);
  check('both within reach under an open shape',$$('.note .undo').length===2 && isClear() && hangsUnder() && $$('.note').every(n => box(n).bottom<=innerHeight-14));
  check('which gets lower and scrolls',$('.fan').scrollHeight>$('.fan').clientHeight && isAt($('.shape'),goal()));
  for (const answer of $$('.ans button')) check('reachable above two notes',isReachable(answer));
  $('.q').scrollIntoView({block:'nearest'}); $('.q').scrollTop = 9999;
  check('the question too',isReachable($('.q')) && $('.q').scrollTop+$('.q').clientHeight>=$('.q').scrollHeight-1);
  // He rests on the upper Undo.
  const upper = $('.undo'), where = () => JSON.stringify([goal(),box(upper)]), before1 = where();
  point(upper); await wait(600);
  check('they stay while he rests on Undo',isShown($('.fan')) && where()===before1 && upper.matches('.hover'));
  show([thread('fir',[session('fir',{line:'Short'})])]);
  check('also when a state comes',where()===before1);
  press(...middle(upper));
  check('and the click undoes',last('undo')?.action===first.action && notes()==='Removed “Title birch”');
  await arrived();
  check('the lower one moves up',hangsUnder());
  press(...middle($('.undo')));
  check('and takes no click for a moment',last('undo')?.action===first.action);
  await wait(520); press(...middle($('.undo')));
  check('then it does',last('undo')?.action===second.action && !$('.note'));
  show([ash,birch,fir]);
  tracker.deleteEnded(first.action,{}); tracker.deleteEnded(second.action,{});
  await leave(); await until(() => last('hot').rects.length===1);
  check('nothing hangs there any more',!$('.note') && last('hot').rects.length===1);

  // He rests on a note while the photos get news that needs more room.
  show([ash,fir]); await openCard(); remove('ash'); show([fir]); await leave();
  await openCard(); point($('.undo')); await arrived();
  const still1 = JSON.stringify(box($('.note')));
  show([thread('fir',[session('fir',{state:'needsYou',ask:{question:'Plant it? '.repeat(30),answers:['Yes','No']}})])]);
  check('a note never moves under his pointer',JSON.stringify(box($('.note')))===still1 && goal().bottom+12<=box($('.note')).y);
  tracker.pointer(goal().x+60,goal().y+160); await arrived();
  check('but when he leaves it',hangsUnder() && goal().bottom>box($('.fan')).y+200);
  await undo(); show([ash,fir]); tracker.deleteEnded(last('delete').action,{}); await leave();

  // Two presses on one spot, while something else slides under it.
  {
    const maple = thread('maple',[session('maple',{state:'needsYou',ask:{question:'Plant this tree? '.repeat(8),answers:Array.from({length:5},(_,i)=>String(i).repeat(60))}})]);
    const underNote = async () => {
      show([ash,maple]); await openCard(); remove('ash'); show([maple]); await leave(); await openCard();
      return restOn($('.note .undo'));
    };
    const isAnswer = at => !!document.elementFromPoint(...at)?.closest('.ans button');
    let at = await underNote(), undos = count('undo');
    press(...at); await until(() => isAnswer(at),250); press(...at);
    check('a double click on Undo in a note answers nothing',count('undo')===undos+1 && !isShown($('.said')));
    await arrived();
    check('though an answer lies there then',isAnswer(at));
    show([ash,maple]); tracker.deleteEnded(last('undo')?.action,{}); await leave();
    at = await underNote();
    tracker.deleteEnded(last('delete').action,{}); await until(() => isAnswer(at),250); press(...at);
    check('nor does a click that comes just too late for Undo',!$('.note') && !isShown($('.said')));
    await leave();

    show([ash,birch]); await openCard(); remove('ash'); const one = last('delete'); remove('birch'); const two = last('delete');
    show([maple]); await leave(); await openCard();
    $('.fan').scrollTop = 9999; await wait(50);
    at = await restOn($('.ans button'));
    const early = count('open');
    press(...at); await wait(120);
    const photoCame = !!document.elementFromPoint(...at)?.closest('.top');
    press(...at);
    check('a double click on an answer in a scrolled shape opens nothing',photoCame && isShown($('.said')) && count('open')===early);
    await wait(520); $('.said .undo')?.click();
    for (const {action} of [one,two]) tracker.deleteEnded(action,{});
    await leave();

    show([thread('pine',[session('pine',{state:'needsYou',working:true,ask:{question:'Water it?',answers:['Yes','No, not before spring']}})])]); await openCard();
    remove('pine'); await wait(520);
    at = await restOn($$('.ans button')[1]);
    press(...at); await wait(120);
    const answerCame = isAnswer(at);
    press(...at);
    check('a double click on Keep it answers nothing',answerCame && text('.q')==='Water it?' && !isShown($('.said')));
    await leave();
  }

  const menu = thread('menu',[session('seed',{state:'needsYou',working:true,atMenu:true})]);
  for (const [item,question] of [[herbs,'Still running. Stop it and remove it?'],[menu,'Waiting at a menu. Close it and remove it?']]) {
    show([item,fir]); await openCard();
    const before = count('delete');
    remove(item.key); await leave();
    check('asks in the place of the question and stays',isShown($('.q')) && text('.q')===question && box($('.q')).top>=box($('.body')).bottom && box($('.ans')).top>=box($('.q')).bottom);
    check('choices',$$('.ans button').map(b=>b.textContent).join('|')==='Yes, remove|Keep it');
    await wait(520); $$('.ans button')[1].click();
    check('kept',count('delete')===before && !$('.ans button'));
    remove(item.key);
    await wait(520); $('.ans button').click();
    const yes = last('delete');
    check('confirmed '+item.key,yes.ids.join()===item.sessions[0].id && yes.asked.join()===item.sessions[0].id && isShown(lost(item.key)));
    show([fir]);
    tracker.deleteEnded(yes.action,{});
    check('finished',!$('.undo,.note'));
    await leave();
  }
  show([beds,fir]); await openCard();
  $('.ans button').click();
  check('reply pending',text('.said span')==='Add it');
  const asked = performance.now();
  remove('beds');
  show([fir]);
  point(photo('fir'));
  check('reply bar gone',$$('.undo').length===1 && isShown(lost('beds')) && !$('.note'));
  await leave();
  check('its title in the note',notes()==='Removed “Plant beds”');
  await until(() => performance.now()-asked>8200,9000);
  check('reply cancelled',!last('answer'));
  check('Undo outlasts its bar',isShown($('.undo')) && (window.shape.still() || getComputedStyle($('.time')).scale==='0 1'));
  await openCard();
  show([beds,fir]);
  tracker.deleteEnded(last('delete').action,{a:'Could not remove'});
  check('failed removal',text('.item[data-thread=beds] .error')==='Could not remove' && !$('.note,.undo'));
  await leave();
  check('its message goes along',notes()==='Could not remove');
  show([elm,fir]); await openCard();
  const before = count('delete');
  const context = (ctrl=false) => {
    point(photo('elm'));
    photo('elm').dispatchEvent(new MouseEvent(ctrl?'click':'contextmenu',{bubbles:true,cancelable:true,button:ctrl?0:2,ctrlKey:ctrl}));
  };
  context(); await leave();
  check('menu holds the photos',isShown($('.fan')) && last('menu').name==='Title leaf');
  tracker.menuEnded(false);
  check('menu dismissed',count('delete')===before);
  context(true);
  check('control click',count('menu')===2 && last('menu').name==='Title leaf' && !last('open'));
  show([bud,fir]);
  tracker.menuEnded(true);
  check('menu keeps original ids',count('delete')===before+1 && last('delete').ids.join()==='leaf');
  await wait(520); $('.p').click();
  check('the icon opens the first that is not Removed',last('open')?.id==='fir');
  if (last('open')) end('open'); tracker.leave(); await arrived();
  tracker.deleteEnded(last('delete').action,{});
  await openCard();
  context();
  check('another menu',last('menu').name==='Title bud');
  show([bud,fir],{problem:"Can't read Orca"});
  tracker.menuEnded(true);
  check('problem cancels menu',!$('.fan') && count('delete')===before+1);
  tracker.leave();
  show([herbs,fir]); await openCard();
  remove('herbs');
  show([fir]);
  await leave();
  check('vanished confirmation lets go',!$('.fan'));
  show([oak,fir]); await openCard();
  remove('oak');
  const again = last('delete').action;
  show([fir]); await wait(520);
  $('.p').click();
  check('icon after deletion',last('open')?.id==='fir');
  if (last('open')) end('open');
  await leave(); await openCard(); await settled($('.fan'));
  await undo();
  show([oak,fir]);
  tracker.deleteEnded(again,{});
  check('restore in reopened card',isShown(photo('oak')));
  await leave();
  show([oak,fish]); await openCard();
  remove('oak'); show([fish]);
  check('stays for its Undo',isShown($('.fan')) && isShown($('.undo')));
  tracker.deleteEnded(last('delete').action,{});
  check('folds when nothing is left',!$('.fan') && goal().height===58 && (window.shape.still() || $('.shape').getAnimations().length===2));
  await leave();

  // A bin takes a click only where he sees it.
  {
    const heights = Object.getOwnPropertyDescriptor(window,'innerHeight');
    Object.defineProperty(window,'innerHeight',{value:420,configurable:true}); dispatchEvent(new Event('resize'));
    const maple = thread('maple',[session('maple',{state:'needsYou',ask:{question:'Plant this tree? '.repeat(18),answers:Array.from({length:5},(_,i)=>String(i).repeat(60))}})]);
    show([maple,fir]); await openCard();
    const fan = $('.fan'), other = $('.item[data-thread=fir] .bin'), at = middle(other), under = () => document.elementFromPoint(...at)?.closest('button');
    point($('.item[data-thread=maple] .photo'));
    check('a bin he does not see lets the click through to the photo',!isShown(other) && under()?.matches('.hit'));
    tracker.pointer(...at);
    check('it is red at once when he lands on it',other.matches('.hover') && under()===other);
    check('a bin that takes the click is visible even on the first frame',isShown(other));
    fan.scrollTop = 9999; await wait(100); tracker.pointer(...at);
    const isBare = !$('.hover');
    fan.scrollTop = 0; await until(() => $('.hover'),500);
    check('also when it comes under him as he scrolls',isBare && other.matches('.hover') && under()===other);
    point($('.item[data-thread=maple] .photo'));
    const [opens,deletes] = [count('open'),count('delete')];
    press(...at);
    check('and what he does not see removes nothing',count('delete')===deletes && count('open')===opens+1 && last('open').id==='fir');
    if (count('open')>opens) end('open');
    Object.defineProperty(window,'innerHeight',heights); dispatchEvent(new Event('resize'));
    await leave();
  }

  // Tucked away Swift says nothing about the pointer, and it may rest on the lower Undo.
  show([ash,birch,fish]); await openCard();
  remove('ash'); const ended = last('delete').action; remove('birch'); const kept = last('delete').action;
  show([fish]); tracker.tuck(true); await turned(); await arrived(); await wait(520);
  const isUnder = $$('.note').length===2 && hangsUnder(), spot = middle($$('.note .undo').sort((a,b) => box(a).y-box(b).y)[1]);
  tracker.deleteEnded(ended,{}); await arrived(); await wait(520);
  press(...spot);
  check('tucked away no note moves',isUnder && last('undo')?.action===kept && !$('.note'));
  if ($('.undo')) $('.undo').click();
  show([birch,fish]); tracker.deleteEnded(kept,{}); tracker.tuck(false); await turned();
  {
    show([ash,fish]); await openCard($('.p[data-pj=pond]'));
    const before = count('delete'), opens = count('open'), there = middle($('.bin'));
    point($('.p[data-pj=garden]'));
    const at = middle($('.bin')), incoming = $('.fan');
    tracker.pointer(...at); press(...at);
    check('the outgoing photo cannot remove or open the invisible incoming one',leaving().length && !isShown(incoming) && count('delete')===before && count('open')===opens);
    // getAnimations() can be empty just before the end of the motion tells the page to look again.
    tracker.pointer(...there); await Promise.all([settled(surface),settled(incoming)]);
    check('the incoming bin lights under a pointer that got there first',$('.bin').matches('.hover') && isShown($('.bin')));
    const now = count('delete');
    press(...there);
    check('as soon as the switch ends the bin works',count('delete')===now+1 && last('delete').ids.join()==='ash');
  }
  tracker.deleteEnded(last('delete').action,{}); await leave();
  show([oak,fir]); await openCard();
  remove('oak'); show([fir]);
  tracker.deleteEnded(last('delete').action,{past:'Past failed',old:'Old failed'});
  check('failure notes follow the sessions even with reversed keys',notes()==='Old failed|Past failed');
  // ---- part find
  const find = () => $('.find').click();
  const input = () => $('.finder input');
  // Find is gone at once, the keyboard goes back when the shape has folded.
  const closed = async () => { await until(() => !last('typing').on); return !$('.finder') && !last('typing').on; };
  // The small room comes when the page has heard that the motion is over.
  const folded = () => until(() => last('room').width!=null);
  const isFilled = () => isAt(surface,goal()) && isAt($('.finder'),new DOMRect(goal().x,goal().y+58,goal().width,goal().height-58));
  // Between Find and the photos it is never only the row.
  const staysOpen = async act => {
    let isOpen = true;
    act();
    await until(() => { isOpen &&= box(surface).height>170; return atRest(); });
    return isOpen;
  };
  const search = value => {
    input().value = value;
    input().dispatchEvent(new Event('input',{bubbles:true}));
  };
  const row = id => $(`.rw[data-thread="${id}"]`);
  const rows = () => $$('.rw[data-thread]').map(r=>r.dataset.thread).join();
  const states = () => $$('.rw small').map(s=>s.textContent).join();
  const marked = () => $$('.rw.on').map(r=>r.dataset.thread).join();
  const past = (id,more={}) => session(id,{open:false,canReopen:true,day:'yesterday',...more});
  const winter = thread('winter',[past('snow'),past('frost')],'pond');
  const gone = thread('gone',[past('gone',{canReopen:false,problem:'Folder missing'})]);
  const archive = [winter,gone,...Array.from({length:10},(_,i)=>thread('pot'+i,[past('pot'+i)]))];
  const ask = thread('beds',[beds.sessions[0],session('seed')]);
  const all = [fish,herbs,ask,...archive];
  show(all); await until(atRest);
  const places = lefts();
  find();
  check('Find fades in',getComputedStyle($('.finder')).opacity==='0');
  check('it is the same shape, with its size at once',$('.finder').closest('.shape')===surface && goal().width===440 && goal().height===58+$('.finder').offsetHeight && goal().y===6 && goal().right===innerWidth-14 && last('hot').rects.length===1 && isHot() && last('room').width==null);
  const sizing = surface.getAnimations();
  check('it unfolds unless motion is off',still ? isAt(surface,goal()) : sizing.length===2 && sizing.every(a => a.effect.getComputedTiming().endTime<=260));
  check('with Reduce Motion it only fades',!still || document.getAnimations().every(a => a.effect.getKeyframes().every(k => !('transform' in k))));
  check('a state restarts nothing while it unfolds',leavesMotion(() => show(structuredClone(all))));
  key('ArrowDown'); key('ArrowDown');
  let steady = true, unscrolled = true;
  await until(() => { steady &&= lefts()===places && Math.abs(box(surface).right-innerWidth+14)<.1; unscrolled &&= !$('.clip').scrollTop; return atRest(); });
  check('no icon moves while it unfolds, nor the right edge',steady);
  check('nothing slides in it when he uses the keys at once',unscrolled && marked()==='fish' && isFilled());
  key('ArrowUp'); key('ArrowUp');
  check('nothing moves in it at rest',atRest());
  check('Find takes keyboard',isShown(input()) && last('typing').on && document.activeElement===input() && isInHot(input()));
  check('open rows',rows()==='beds,herbs,fish' && text('.rw b')==='Plant beds' && states()==='needs you,working,' && $$('.rw .tile').map(t=>t.textContent).join()==='G,G,P');
  const paper = node => getComputedStyle(node).backgroundColor, clear = 'rgba(0, 0, 0, 0)';
  const look = node => { const dot = getComputedStyle(node,'::before'); return [getComputedStyle(node).color,paper(node),dot.width,dot.backgroundColor].join(' '); };
  check('what needs him is white with a red dot',look($('.rw .needs'))===`rgb(255, 255, 255) ${clear} 9px rgb(240, 80, 46)` && $$('.rw .needs').length===1 && getComputedStyle(row('beds')).color===getComputedStyle(row('fish')).color);
  check('what works is grey with a blue one',look($('.rw .works'))===`rgb(174, 179, 191) ${clear} 9px rgb(127, 188, 255)`);
  check('the mark itself says what Enter opens',marked()==='beds' && paper(row('beds'))==='rgba(255, 255, 255, 0.1)' && paper(row('fish'))===clear && !$('.rw svg:not(.tile)'));
  check('graphite like the row',!document.querySelector('.paint') && [$('.finder'),$('.head'),$('.rows')].every(n => paper(n)===clear));
  check('no ring around the box',getComputedStyle(input()).outlineStyle==='none');
  await openCard();
  check('no hover card in Find',!$('.fan') && isShown(input()));
  tracker.leave(); find();
  check('Find folds, off its clicks',leaving().length===1 && goal().height===58 && last('hot').rects.length===1 && isHot() && (still ? last('room').height===108 : last('room').width==null));
  check('the keyboard stays until it has folded',last('typing').on===!still);
  check('second click closes',await closed() && isAt(surface,goal()));
  await until(() => !leaving().length);
  check('then its room goes',!leaving().length && last('room').width>0);
  // A repeat that nothing takes makes macOS beep.
  const isTaken = () => { const e = new KeyboardEvent('keydown',{key:'Escape',repeat:true,bubbles:true,cancelable:true}); document.body.dispatchEvent(e); return e.defaultPrevented; };
  find(); await arrived(); key('Escape');
  const isTakenAtOnce = isTaken();
  await folded();
  check('Escape holds keyboard',!$('.finder') && last('typing').on);
  check('and its repeats, from the start',isTakenAtOnce && isTaken());
  key('Escape','keyup');
  check('Escape releases',!last('typing').on);
  find(); await arrived(); key('Escape'); key('Escape','keyup');
  check('a quick one too',await closed());
  find(); await arrived(); tracker.stopTyping();
  check('lost keyboard closes Find',await closed());
  find(); await arrived(); tracker.stopTyping();
  const typings = () => sent.filter(m => m.type==='typing' && m.on).length, asked = typings();
  find();
  check('and Find asks for it again, also while it still folds',typings()===asked+1 && last('typing').on && document.activeElement===input());
  find(); await closed();
  find(); await arrived(); tracker.tuck(true);
  check('tucked away, the keyboard stays until then too',!$('.finder') && last('typing').on===!still && await closed() && goal().width===56);
  tracker.tuck(false); await turned();
  find(); await arrived(); press(...middle($('.p'))); press(...middle($('.p')));
  check('icon closes Find',await closed());
  check('a double click on it opens nothing',!last('open'));
  if (last('open')) end('open');
  await wait(520);
  find(); await arrived();
  const more = $$('.finder button').find(b=>b.textContent.trim()==='Show 12 closed');
  check('closed count',isShown(more) && !row('winter'));
  more.click();
  check('closed rows',rows().startsWith('beds,herbs,fish,winter,gone,pot0,') && $$('.rw').length===15 && $$('.rw.old').length===12 && text('.finder').includes('The next message in a closed one costs more.'));
  check('closed date',row('winter').querySelector('small').textContent.includes('yesterday'));
  check('unavailable',row('gone').disabled && row('gone').textContent.includes('Folder missing'));
  row('winter').click();
  check('second click on Show closed opens nothing',!last('open') && isShown(input()));
  await wait(520);
  const list = $('.rows');
  list.scrollTop = 100;
  check('scrollable results, at most 372 high',list.clientHeight===372 && list.scrollTop===100 && goal().height===58+58+372);
  const innerHeights = Object.getOwnPropertyDescriptor(window,'innerHeight');
  const makePage = height => { Object.defineProperty(window,'innerHeight',height); dispatchEvent(new Event('resize')); };
  makePage({value:420,configurable:true});
  check('lower on a small page',list.clientHeight===420-14-6-58-58 && list.scrollTop===100 && goal().bottom===420-14 && isFilled());
  makePage(innerHeights);
  check('and back',list.clientHeight===372 && isFilled());
  find(); find(); await arrived();
  const tall = goal().height;
  search('feed');
  check('the height follows while he types',goal().height===58+58+8+50+8 && (still || box(surface).height>goal().height && surface.getAnimations().length===1));
  await until(atRest);
  check('down to the one row',isFilled());
  search('');
  check('and up again',goal().height===tall && (still || box(surface).height<tall));
  await arrived();
  search('fRoSt');
  check('closed title match',rows()==='winter' && text('.rw b')==='Title frost');
  search('PoNd'); await arrived();
  check('project matches both',rows()==='fish,winter');
  check('project named and lit',text('.rw i')==='pond' && $$('.rw mark').map(m=>m.textContent).join()==='pond,pond' && text('.rw b')==='Feed fishpond');
  const lit = $$('.rw mark')[1], pressed = document.elementFromPoint(...middle(lit));
  show(all);
  check('news does not take what he presses',!lit.isConnected && pressed?.isConnected && !!pressed.closest('.rw'));
  search('feed');
  check('title lit',text('.rw mark')==='Feed' && text('.rw b')==='Feed fish' && !$('.rw i'));
  search('thistle');
  check('no matches',!$('.rw') && text('.emp')==='No session with that name');
  // The list has just grown because he typed, and the click counts.
  search('frost'); row('winter').click();
  check('newest closed',last('open')?.id==='frost' && await closed());
  end('open');
  find(); row('beds').click();
  check('shown open session',last('open').id==='a' && await closed());
  end('open');
  find(); await arrived();
  const top = box(row('herbs')).top;
  show([fish,ask,thread('herbs',[session('b')]),...archive]);
  check('live status, stable rows',rows()==='beds,herbs,fish' && box(row('herbs')).top===top && states()==='needs you,,');
  find(); show(all); find(); search('garden'); await wait(520);
  const before = count('open');
  key('Enter'); await folded();
  check('Enter waits for release',count('open')===before && !$('.finder') && last('typing').on);
  key('Enter','keyup');
  check('Enter opens first',count('open')===before+1 && last('open').id==='a' && !last('typing').on);
  end('open');
  find(); search('pond'); await arrived(); key('Enter'); key('Enter','keyup');
  check('a quick Enter opens when he lets go, and the keyboard is still here',count('open')===before+2 && last('open').id==='p' && last('typing').on===!still);
  check('and goes back when Find has folded',await closed() && count('open')===before+2);
  end('open');
  find(); search('pond'); await wait(520); key('Enter');
  const since = performance.now();
  await wait(1800);
  check('missing keyup still waiting',count('open')===before+2 && last('typing').on);
  await until(() => !last('typing').on,1500);
  check('missing keyup opens after two seconds',count('open')===before+3 && last('open').id==='p' && performance.now()-since>1990 && await closed());
  end('open');
  const context = node => { point(node); node.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,button:2})); };
  find(); await arrived(); context(row('herbs'));
  check('row menu',last('menu')?.name==='Pick herbs');
  const isTurned = await staysOpen(() => tracker.menuEnded(true));
  check('menu asks on card',await closed() && isShown($('.fan')) && text('.item[data-thread=herbs] .q')==='Still running. Stop it and remove it?' && !last('delete'));
  check('Find turns into the photos, never only the row between',isTurned && isAt(surface,goal()) && goal().height===58+$('.fan').offsetHeight && document.querySelector('.paint')?.style.getPropertyValue('--c')==='#8fb4e8' && !leaving().length);
  await wait(520); $$('.item[data-thread=herbs] .ans button').at(-1).click(); await leave();
  // The pointer still lies where the row was, and that is outside the smaller shape.
  const works = (id,project) => thread(id,[session(id,{state:'running',working:true})],project);
  show([...Array.from({length:6},(_,i)=>works('moss'+i)),works('low','pond')]); find(); await arrived();
  const [,lowY] = middle(row('low'));
  context(row('low'));
  tracker.menuEnded(true); await wait(800);
  check('it still asks when the row was lower than the photos',lowY>goal().bottom+8 && isShown($('.fan')) && text('.q')==='Still running. Stop it and remove it?' && !last('typing').on);
  $$('.ans button').at(-1)?.click(); await leave();
  show([fish,...Array.from({length:10},(_,i)=>thread('fern'+i))]);
  await openCard();
  const was = count('open');
  const isStillOpen = await staysOpen(() => { $('.name .more').click(); $('.rw')?.click(); });
  check('second click on more opens nothing',count('open')===was && isShown(input()));
  check('overflow finds project',!$('.fan') && input()?.value==='garden' && document.activeElement===input() && $$('.rw').length===10 && !row('fish'));
  check('the photos turn into Find, never only the row between',isStillOpen && isFilled() && goal().width===440 && !leaving().length && !document.querySelector('.paint'));
  await wait(520); find(); await leave();
  const eight = planted('ash','birch','cedar','elm','fir','hazel','larch','maple');
  show(threadsOf(eight),{projects:eight}); await openCard();
  check('the tool does that too',await staysOpen(find) && !$('.fan') && isShown(input()));
  check('as wide as the row with its tools where that is more than 440',goal().width===rowWidth(8)+80 && isFilled() && box($('.rw')).width===goal().width-16);
  find(); await leave();
  show([fish,...Array.from({length:10},(_,i)=>thread('fern'+i)),...archive]); find();
  $('.rows').scrollTop = 9999;
  const place = $('.rows').scrollTop;
  $('.rows .more').click();
  check('Show closed keeps the place',place>0 && $('.rows').scrollTop===place);
  await wait(520);
  show(all,{problem:"Can't read Orca"});
  check('problem closes Find',!$('.finder') && goal().height===58 && isAt(surface,goal()) && await closed());
  tracker.leave();
  show([fish,beds]); find();
  const opens = count('open');
  await arrived(); key('Enter'); find(); key('Enter','keyup'); row('fish').click(); end('open');
  check('reopening Find cancels previous Enter',await closed() && count('open')===opens+1 && last('open').id==='p');
  show([fish,gone]); find();
  show([fish,herbs]); search('garden'); await arrived();
  context(row('herbs'));
  tracker.menuEnded(true); await arrived();
  check('newly opened project gets confirmation',isShown($('.fan')) && text('.q')?.includes('Still running'));
  await wait(520); $$('.ans button').at(-1).click(); await leave();
  find(); await arrived();
  const [clientX,clientY] = middle(row('herbs'));
  const isOurs = () => last('hot').rects.some(r => clientX>=r.x && clientX<r.x+r.width && clientY>=r.y && clientY<r.y+r.height);
  press(clientX,clientY);
  check('second click after Find closed stays off Orca',!$('.finder') && isOurs() && !last('room').width);
  await wait(520);
  check('then Orca gets its clicks',await closed() && !isOurs() && last('room').width>0);
  end('open');
  await wait(520);
  const reeds = thread('reeds',[session('r',{state:'needsYou'})],'pond');
  show([fish,herbs,beds,reeds,gone,winter]); find(); await arrived();
  check('needs him, works, the rest',rows()==='beds,reeds,herbs,fish' && $$('.rw.gap').map(r=>r.dataset.thread).join()==='herbs');
  check('first is marked',marked()==='beds');
  key('ArrowDown'); key('ArrowDown');
  check('arrow down',marked()==='herbs');
  key('ArrowUp');
  check('arrow up',marked()==='reeds');
  point(row('fish'));
  check('pointer marks',marked()==='fish');
  key('ArrowDown');
  check('mark stops at the end',marked()==='fish');
  key('ArrowUp'); tracker.pointer(middle(row('fish'))[0]+2,middle(row('fish'))[1]);
  check('a resting pointer leaves the mark',marked()==='herbs');
  show([fish,thread('herbs',[session('b')]),beds,reeds,gone,winter]);
  check('mark survives news',marked()==='herbs' && rows()==='beds,reeds,herbs,fish');
  check('Tab skips the rows',$$('.rw').every(r=>r.tabIndex===-1));
  $('.rows .more')?.focus(); $('.rows .more')?.click(); await wait(520);
  check('mark survives closed ones',marked()==='herbs' && document.activeElement===input());
  key('ArrowDown'); key('ArrowDown');
  check('mark skips what cannot open',row('gone').disabled && marked()==='winter');
  search('e');
  check('typing marks the first',marked()===rows().split(',')[0]);
  search(''); await arrived(); point($$('.rw')[1]); search('garden');
  check('and only that, with the pointer on another',$$('.rw').length>1 && marked()===rows().split(',')[0]);
  search('garden'); search(''); key('ArrowDown'); key('Enter'); key('Enter','keyup');
  check('Enter opens the marked one',await closed() && last('open').id==='r');
  end('open'); await wait(520);
  show(Array.from({length:14},(_,i)=>thread('fern'+i))); find(); await arrived();
  const inside = () => { const a=box($('.rw.on')), b=box($('.rows')); return a.top>=b.top && a.bottom<=b.bottom; };
  check('more below fades',$('.rows').classList.contains('cut'));
  for (let i=0;i<9;i++) key('ArrowDown');
  check('list follows the mark',marked()==='fern9' && inside() && $('.rows').scrollTop>0);
  for (let i=0;i<9;i++) key('ArrowDown');
  await wait(50);
  check('end of the list',marked()==='fern13' && inside() && !$('.rows').classList.contains('cut'));
  for (let i=0;i<20;i++) key('ArrowUp');
  check('back to the top',marked()==='fern0' && $('.rows').scrollTop===0);
  show([thread('fern0',[session('other')])]);
  const early = count('open');
  key('Enter'); key('Enter','keyup');
  check('Enter waits after a change',count('open')===early && isShown(input()));
  find(); await closed();

  const ferns = Array.from({length:14},(_,i)=>thread('fern'+i)), cane = thread('cane',undefined,'pond');
  {
    show(ferns); find(); await arrived();
    const list = $('.rows'), opens = count('open');
    point(list); list.scrollTop = 300;
    show(ferns); await wait(80);
    press(...middle(row('fern8')));
    check('news just as he scrolls leaves the result clickable',list.scrollTop===300 && count('open')===opens+1 && last('open').id==='fern8');
    if (input()) find();
    else end('open');
    await closed(); await leave();
  }
  show([thread('ash'),thread('birch'),...ferns,cane]); await openCard();
  for (const bin of $$('.bin')) bin.click();
  show([...ferns,cane]); find(); await arrived();
  const isClear = many => $$('.note').length===many && hangsUnder() && $$('.note').every(n => box(n).bottom<=innerHeight-14) && $$('.note .undo').every(n => isInHot(n) && document.elementFromPoint(...middle(n))===n);
  check('two notes under Find',isClear(2) && isFilled());
  find(); await closed(); await openCard($('.p[data-pj=pond]'));
  $('.bin').click(); show(ferns); await leave(); find(); await arrived();
  check('three, and Find gets lower',isClear(3) && isFilled() && $('.rows').clientHeight===372-54 && $('.rows').classList.contains('cut'));
  // Two presses on one spot, while the list grows under it.
  const [undoX,undoY] = middle($$('.note .undo').sort((a,b) => box(a).y-box(b).y)[0]), undos = count('undo'), sessions = count('open');
  const isRow = () => !!document.elementFromPoint(undoX,undoY)?.closest('.rw');
  tracker.pointer(undoX,undoY); await wait(600);
  press(undoX,undoY); await until(isRow,250); press(undoX,undoY);
  check('a double click on Undo under Find opens nothing',count('undo')===undos+1 && count('open')===sessions && isShown(input()));
  await arrived();
  check('though a row lies there then',isRow() && $('.rows').clientHeight===372 && isClear(2));
  await wait(520); press(undoX,undoY);
  check('and after half a second it opens',count('open')===sessions+1);
  end('open'); await closed(); await leave();
  {
    tracker.place({corner:'bl',x:40,y:150});
    find(); await arrived();
    const at = middle(row('fern2')), menus = count('menu'), opens = count('open');
    tracker.pointer(...at);
    tracker.deleteEnded(last('delete').action,{});
    const slid = document.elementFromPoint(...at)?.closest('.rw');
    slid?.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,button:2}));
    check('a Find result that slides under him offers no removal',slid && slid!==row('fern2') && count('menu')===menus);
    if (count('menu')>menus) tracker.menuEnded(false);
    search('fern9'); press(...middle(row('fern9')));
    check('typing a new search immediately releases its results',count('open')===opens+1 && last('open').id==='fern9');
  }
  // ---- part expansion
  tracker.place({corner:'tr',x:Math.floor((innerWidth-107)/2),y:60});
  show([fish,beds,herbs]);
  const anchor = box($('.icons')), centre = anchor.x+anchor.width/2;
  for (const project of ['garden','pond','garden']) {
    await openCard($('.p[data-pj='+project+']'));
    const fan = $('.fan');
    check(project+' opens around the same icons',isAt($('.icons'),anchor) && isAt(surface,goal()) &&
      Math.abs(middle(fan)[0]-centre)<1 && box(fan).width===(project==='garden' ? 516 : 334));
    check('the tools and cards remain reachable',[$('.find'),$('.tuck'),...$$('.hit')].every(isInHot));
  }
  await leave();
  check('closing returns to the same row',isAt($('.icons'),anchor) && !$('.fan'));
  for (const corner of ['tr','tl']) {
    pullByIcon(innerWidth/2+(corner==='tr' ? 10 : -70),80); tracker.leave(); await until(atRest); await leave();
    const rest = box($('.icons')), at = rest.x+rest.width/2;
    check(corner+': it hangs there, in the middle',!!$('.shape.left')===(corner==='tl') && last('place').corner===corner);
    for (const project of ['garden','pond','garden']) {
      const icon = $('.p[data-pj='+project+']');
      point(icon); await until(() => $('.fan') && icon.ariaExpanded==='true');
      check(corner+': '+project+' is around the icons from the start',throughout(() => isAt($('.icons'),rest) && Math.abs(middle($('.fan'))[0]-at)<1
        && box(surface).left<=rest.left-8.9 && box(surface).right>=rest.right+8.9));
      // WebKit would drop the other motions of the surface, and its size would jump ahead of its place.
      check(corner+': the surface animates no property of its own',surface.getAnimations().every(a => !a.transitionProperty?.startsWith('--')));
      await arrived();
    }
    const photos = $('.fan'), was = box(photos).x;
    tracker.leave(); await until(() => photos.inert);
    check(corner+': what closes stays there too',throughout(() => isAt($('.icons'),rest) && Math.abs(box(photos).x-was)<1));
    await leave();
    await openCard($('.p[data-pj=garden]'));
    tracker.tuck(true);
    check(corner+': tucked away with a card open its icons stay there',throughout(() => isAt($('.icons'),rest)));
    await turned(); tracker.tuck(false); await turned();
  }
  pullByIcon(120,150);
  await until(atRest);
  await leave();
  const near = box($('.icons'));
  await openCard($('.p[data-pj=garden]'));
  check('near the left edge only the panel shifts inward',isAt($('.icons'),near) && goal().left===14 && isAt(surface,goal()));
  // ---- part place
  const mouse = (type,node,x,y) => node?.dispatchEvent(new MouseEvent(type,{bubbles:true,cancelable:true,detail:1,clientX:x,clientY:y}));
  // What the page hears in WebKit, in that order: `drop` comes before the button's own events, and the click also after a pull.
  const hold = (x,y) => { const node = document.elementFromPoint(x,y); mouse('mousedown',node,x,y); return node; };
  const drag = (x,y) => tracker.drag(x,y);
  const letGo = (node,x,y) => { tracker.drop(); mouse('mouseup',node,x,y); mouse('click',node,x,y); };
  const pull = (x,y,toX,toY) => { const node = hold(x,y); drag(x+(toX-x)/2,y+(toY-y)/2); drag(toX,toY); letGo(node,toX,toY); };
  const gaps = (corner,r=goal()) => [corner[1]==='l' ? r.x : innerWidth-r.right, corner[0]==='t' ? r.y : innerHeight-r.bottom].join();
  // How far to pull it from where it rests to get it that far from that corner.
  const way = (corner,x,y,r=goal()) => [(corner[1]==='l' ? x : innerWidth-x-r.width)-r.x,(corner[0]==='t' ? y : innerHeight-y-r.height)-r.y];
  const carry = async (corner,x,y,node=isShown(few) ? few : $('.p')) => {
    tracker.leave(); await arrived(); await until(atRest);
    const [fromX,fromY] = middle(node), [byX,byY] = way(corner,x,y);
    pull(fromX,fromY,fromX+byX,fromY+byY);
  };
  const put = () => { const {corner,x,y} = last('place') ?? {}; return [corner,x,y].join(); };
  const isMoved = (byX,byY,r=goal()) => isAt(surface,new DOMRect(r.x+byX,r.y+byY,r.width,r.height));
  const isPulled = () => !!surface.style.transform;
  const spots = () => $$('.p').map(p => [box(p).x,box(p).y].map(n => n.toFixed(1)).join()).join(' ');
  const freeze = (motion,ms,look) => { if (!motion) return null; motion.pause(); motion.currentTime = ms; const seen = look(); motion.play(); return seen; };
  const asked = (id,answers=['Yes','No'],more={}) => thread(id,[session(id,{state:'needsYou',ask:{question:'Water?',answers},...more})]);
  const others = [['birch','#336655'],['cedar','#884422'],['fir','#225588']].map(([name,colour]) => ({...pond,name,colour,tile:colour}));
  const woods = [asked('sow'),thread('beans'),thread('rest'),...others.map(p => thread(p.name,undefined,p.name))], projects = [garden,...others];
  const grow = more => show(structuredClone(woods),{projects,...more});
  const icon = name => $(`.p[data-pj=${name}]`);

  tracker.place({corner:'bl',x:40,y:30});
  grow();
  check('it hangs where he had put it',gaps('bl')==='40,30' && isAt(surface,goal()) && atRest() && isHot() && !last('place'));
  tracker.place(null); tracker.place({corner:'tr',x:300,y:200});
  check('Swift is asked only once, a later word may be old',gaps('bl')==='40,30');

  // A press that hardly moves.
  tracker.tuck(true); await turned();
  let [x,y] = middle(few), held = hold(x,y);
  drag(x+6,y); drag(x-4,y+4);
  check('6 px are no pull',!isPulled() && isAt(surface,goal()));
  letGo(held,x-4,y+4);
  check('it is a click',count('tuck')===1 && last('tuck').on===false && !last('place'));
  await turned(); await wait(520);
  [x,y] = middle(icon('fir')); held = hold(x,y); drag(x+5,y+3); letGo(held,x+5,y+3);
  check('on an icon too',last('open')?.id==='fir' && !last('place'));
  end('open'); await leave();

  // A pull, by an icon whose photos are open.
  await openCard(icon('garden')); await until(atRest);
  const wide = goal(), rooms = count('room'), opens = count('open'), tucks = count('tuck');
  [x,y] = middle(icon('garden')); held = hold(x,y);
  check('a press alone changes nothing',isAt(surface,wide) && isShown($('.fan')) && count('room')===rooms);
  drag(x+7,y);
  check('7 px are one: the photos fold, the tools go in',!$('.fan') && goal().height===58 && goal().width===rowWidth(4) && !$('.shape.open'));
  check('with the whole page as its room',last('room').width==null);
  await arrived(); await until(atRest);
  await wait(250);
  check('the shape follows him, and nothing unfolds when he holds it still',isMoved(7,0) && gaps('bl')==='40,30' && !$('.fan') && !$('.shape.open'));
  check('the whole page all the time',last('room').width==null && count('room')===rooms);
  const [roomed,said] = [count('room'),sent.length], look = () => surface.style.cssText.replace(/transform:[^;]*;/,'');
  const watcher = new MutationObserver(() => {}), before = look();
  watcher.observe(document,{subtree:true,childList:true,attributes:true,characterData:true});
  for (let i=1; i<=20; i++) drag(x+7+i*9,y-i*7);
  const changes = watcher.takeRecords();
  check('and then only its transform changes',changes.length===20 && changes.every(c => c.target===surface && c.attributeName==='style') && look()===before && sent.length===said && isMoved(187,-140));
  const steady = () => isMoved(187,-140) && isPulled();
  grow(); check('a state does not move it',steady() && !$('.fan') && !last('place'));
  grow({here:'fir'}); tracker.hold(false); tracker.place(null);
  check('nor does anything else from Swift',steady());
  await wait(250);
  check('nothing unfolds under his hand',!$('.fan') && !$('.shape.open') && steady());
  check('one room for the pull',count('room')===roomed);
  letGo(held,x+187,y-140);
  check('it stays where he lets go',put()==='bl,227,170' && gaps('bl')==='227,170' && !isPulled() && count('place')===1);
  check('and is hot there at once',isHot());
  check('the click at the end opens nothing',count('open')===opens && count('tuck')===tucks);
  await arrived(); await wait(250);
  check('nothing unfolds until he moves on',!$('.fan') && $('.shape.open') && icon('garden').matches('.hover'));
  tracker.pointer(x+187,y-140-25); await arrived(); await until(() => last('room').width!=null);
  const small = () => { const {x,y,width,height} = last('room') ?? {}, r = goal(); return x<=r.x-40 && y<=r.y-40 && x+width>=r.right+40 && y+height>=r.bottom+40 && width<=r.width+80+88 && height===58+88; };
  check('then a small room around it',small());
  [x,y] = middle(icon('garden')); press(x,y);
  check('and the next click counts',count('open')===opens+1);
  end('open'); await leave();

  // By everything else of the row, and by the collapsed icon.
  for (const [what,at] of [['the tool',() => middle($('.find'))],['the ground',() => [box($('.icons')).x-7,goal().bottom-29]],['the ground between',() => [box(icon('birch')).right+4,goal().bottom-29]]]) {
    tracker.pointer(...middle(icon('birch'))); await until(() => isShown($('.find')) && atRest());
    const [px,py] = at(), places = count('place'), start = box($('.icons')).x-9, end = start+rowWidth(4);
    const corner = [start,innerHeight-goal().bottom];
    // The tools go in, and then the row comes under his hand.
    const more = px>end ? px-end+20 : 0;
    pull(px,py,px+20,py-30);
    check('by '+what,count('place')===places+1 && put()==='bl,'+corner.map((n,i) => Math.round(n+[20+more,30][i])).join() && !$('.fan,.finder') && (what==='the tool')===more>0);
    await leave();
  }
  // What he holds folds in with the photos. The shape doesn't jump, and never leaves his hand.
  for (const corner of ['tr','bl']) {
    // At the bottom the name is in the far corner, and that isn't the row.
    for (const [what,selector] of [['the outer tool','.tuck'],...corner==='tr' ? [['the name','.name span'],['+1','.name .more']] : []]) {
      await carry(corner,60,60); await leave(); await openCard(icon('garden')); await until(atRest);
      const [px,py] = middle($(selector)), was = box(surface), node = hold(px,py);
      const isUnder = (atX,atY) => { const r = box(surface); return atX>=r.x+8 && atX<=r.right-8 && !!document.elementFromPoint(atX,atY)?.closest('.shape'); };
      drag(px+5,py+5);
      const now = box(surface), isCalm = still || ['x','y','right','bottom'].every(side => Math.abs(now[side]-was[side]-5)<1);
      let isOn = isPulled() && isUnder(px+5,py+5);
      await until(() => { isOn &&= isUnder(px+5,py+5); return atRest(); });
      drag(px+40,py-30); isOn &&= isUnder(px+40,py-30);
      check(corner+': it stays under his hand when he pulls by '+what,isOn && goal().width===rowWidth(4));
      check(corner+': and does not jump there, by '+what,isCalm);
      drag(px,py); letGo(node,px,py); await leave();
    }
  }
  // He lets go before it has got there.
  await carry('bl',60,60); await leave(); await openCard(icon('garden')); await until(atRest);
  {
    const [px,py] = middle($('.tuck')), node = hold(px,py);
    drag(px+30,py-30); await wait(40);
    const seen = box($('.p'));
    tracker.drop();
    check('nor when he lets go on the way',still || Math.abs(box($('.p')).x-seen.x)<12 && Math.abs(box($('.p')).y-seen.y)<2);
    mouse('click',node,px+30,py-30); await leave(); await until(atRest);
    check('and it is where it belongs',isAt(surface,goal()) && put().startsWith('bl,'));
  }
  tracker.tuck(true); await turned();
  const collapsed = count('tuck');
  await carry('tl',120,90);
  check('by the collapsed icon',put()==='tl,120,90' && count('tuck')===collapsed && isShown(few) && isAt(few,goal()));
  await wait(20); press(...middle(few));
  check('the next click opens it',count('tuck')===collapsed+1 && last('tuck').on===false);
  await turned(); await until(atRest);
  check('to the right from there',gaps('tl')==='120,90' && goal().width===rowWidth(4) && isAt(surface,goal()));

  // What isn't the row can't pull it.
  const stays = async (what,node) => {
    const places = count('place'), r = JSON.stringify(goal()), [px,py] = middle(node), scrolls = $('.fan,.finder');
    const target = hold(px,py);
    drag(px+30,py+40); drag(px+60,py+80);
    const isStill = !!node && node.contains(target) && !isPulled() && JSON.stringify(goal())===r && $('.fan,.finder')===scrolls;
    tracker.drop(); await wait(0);
    check('not by '+what,isStill && count('place')===places);
  };
  await wait(520); show([asked('elm')]); await openCard();
  await stays('the name under the icons',$('.name span'));
  await stays('what is beside it',$('.name'));
  await leave(); show([asked('oak',[]),asked('elm')]); await openCard();
  $('.ans .field')?.click(); await arrived();
  for (const [what,selector] of [['a photo','.hit'],['the question','.q'],['the text field','.ans input'],['an answer','.item:nth-child(2) .ans button']]) await stays(what,$(selector));
  $('.item:nth-child(2) .ans button')?.click(); await wait(520);
  await stays('Undo in the photo',$('.said .undo'));
  key('Escape'); key('Escape','keyup'); await leave();
  await stays('Undo in a note',$('.note .undo'));
  await undo();
  $('.find')?.click(); await arrived();
  await stays('the list in Find',$('.rw')); await stays("Find's field",$('.finder input'));
  const typings = count('typing');
  [x,y] = middle($('.p')); held = hold(x,y); drag(x+20,y+20);
  check('Find folds when he pulls the row',!$('.finder') && isPulled());
  await until(() => !last('typing').on);
  check('and the keyboard goes back',count('typing')===typings+1 && isPulled());
  letGo(held,x+20,y+20); await leave();

  // Where he lets go.
  grow(); tracker.tuck(true); await turned();
  for (const [corner,gx,gy] of [['tr',200,130],['tl',7,200],['bl',250,31],['br',33,44]]) {
    const places = count('place');
    await carry(corner,gx,gy);
    check('in the quarter '+corner,put()===[corner,gx,gy].join() && count('place')===places+1 && gaps(corner)===[gx,gy].join() && isAt(few,goal()) && isHot());
    await carry(corner,-500,-500);
    // At the top right that is where it snaps to.
    // At the page's end it stays further away, or its shadow would be cut off.
    const least = corner[0]==='b' ? '6,30' : '6,6';
    check('inside the page, '+corner,corner==='tr' ? gaps(corner)==='14,6' : put()===corner+','+least && gaps(corner)===least && isAt(surface,goal()));
    await until(atRest);
    const r = box(badge), takes = (px,py) => document.elementFromPoint(px,py)?.closest('.few')===few && last('hot').rects.some(h => px>=h.x && px<h.x+h.width && py>=h.y && py<h.y+h.height);
    check('its badge is in the page and takes clicks, '+corner,isShown(badge) && isInPage(r) && r.right===goal().right+6 && takes(r.right-2,r.y+11) && takes(r.x+11,r.y+2));
  }
  const [bx,by] = [box(badge).right-2,box(badge).y+8]; held = hold(bx,by); drag(bx-10,by-10); await arrived();
  check('by the part of its badge that sticks out it follows him too',isPulled() && isMoved(-10,-10));
  drag(bx,by); letGo(held,bx,by); await until(atRest);
  const [cx,cy] = middle(few); held = hold(cx,cy); drag(cx-9000,cy); drag(cx-9000,cy-90);
  check('it never leaves the page on the way',box(surface).x===6 && box(surface).y===goal().y-90);
  drag(cx-9000,cy+9000);
  check('nor comes closer to its end than 30 px',box(surface).x===6 && box(surface).bottom===innerHeight-30);
  letGo(held,cx-9000,cy+9000);
  check('and stays there',put()==='bl,6,30');
  for (const [gx,gy] of [[14,6],[30,22],[6,6],[14,30]]) {
    await carry('tl',100,100); await carry('tr',gx,gy);
    const mine = last('place');
    check(`it snaps to the usual place from ${gx}, ${gy}`,mine?.type==='place' && Object.keys(mine).length===1 && gaps('tr')==='14,6');
    if (gx!==30) continue;
    check('gliding, unless motion is off',still ? isAt(surface,goal()) && atRest() : surface.getAnimations().length===1 && Math.abs(box(surface).right-innerWidth+30)<2);
    check('with room for the way',still || last('room').width==null);
    await until(atRest); await until(() => last('room').width!=null);
    check('and then the small room',isAt(surface,goal()) && last('room').width===56+14+44 && last('room').height===106);
  }
  // He takes it again while it glides.
  await carry('tl',100,100); await carry('tr',30,22);
  const glide = surface.getAnimations()[0];
  glide?.pause();
  if (glide) glide.currentTime = 30;
  // The browser knows a press only in whole px.
  const caught = box(few), [hx,hy] = middle(few).map(Math.floor);
  held = hold(hx,hy); drag(hx-50,hy+40);
  check('it follows from where he sees it, also in a glide',Math.abs(box(few).x-caught.x+50)<.6 && Math.abs(box(few).y-caught.y-40)<.6 && (still || caught.right<innerWidth-15));
  await wait(260);
  check('and stays so',Math.abs(box(few).x-caught.x+50)<.6 && Math.abs(box(few).y-caught.y-40)<.6);
  glide?.finish();
  letGo(held,hx-50,hy+40);
  await carry('tl',100,100); await carry('tr',14,31);
  check('but not from 25 px away',put()==='tr,14,31' && gaps('tr')==='14,31');

  // A `drop` that never came.
  [x,y] = middle(few); held = hold(x,y); drag(x-300,y+100);
  tracker.pointer(x-300,y+100);
  check('the next word of the pointer ends a pull',!isPulled() && put()==='tr,314,131');
  drag(x-600,y+200);
  check('and nothing pulls any more',!isPulled() && gaps('tr')==='314,131');
  await until(atRest);
  [x,y] = middle(few); hold(x,y); drag(x+50,y); held = hold(x+50,y);
  check('so does the next press',!isPulled() && put()==='tr,264,131');
  letGo(held,x+50,y);
  check('which is a click again',last('tuck').on===false);
  tracker.leave(); await turned();
  drag(300,300); tracker.drop();
  check('Swift alone pulls nothing',!isPulled() && gaps('tr')==='264,131');
  const right = new MouseEvent('mousedown',{bubbles:true,cancelable:true,button:2,clientX:x,clientY:y});
  $('.p').dispatchEvent(right); drag(300,300);
  check('nor does the right button',!isPulled());
  $('.p').dispatchEvent(new MouseEvent('mousedown',{bubbles:true,cancelable:true,ctrlKey:true,clientX:x,clientY:y})); drag(300,300);
  check('nor a press with control',!isPulled());

  // Orca can't be read while he pulls.
  await until(atRest);
  [x,y] = middle($('.p')); held = hold(x,y); drag(x+3,y+90);
  grow({problem:"Can't read Orca"});
  check('a problem does not take it from him',isPulled() && $('.shape.grey') && !$('.fan'));
  drag(x-5,y+95); letGo(held,x-5,y+95);
  check('he can still let go',!isPulled() && put()==='tr,269,226' && isAt(surface,goal()));
  tracker.leave();
  [x,y] = middle($('.p')); pull(x,y,x+5,y+10);
  check('and pull it by a grey icon',put()==='tr,264,236');
  tracker.leave(); grow(); await until(atRest);
  // It gets wider than there is room for, and he lets go without another move.
  [x,y] = middle($('.p')); held = hold(x,y); drag(-900,y+20);
  check('at the left edge',box(surface).x===6);
  grow({problem:"Can't read Orca"});
  const over = box(surface).x;
  letGo(held,-900,y+20);
  check('a problem at the edge does not take it off the page',over<0 && put()==='tl,6,'+goal().y && gaps('tl').startsWith('6,') && isInPage(goal()));
  await until(atRest);
  check('and it glides back in',isAt(surface,goal()));
  tracker.leave(); grow(); await carry('tr',264,236); await leave();

  // Other news in mid-pull.
  [x,y] = middle($('.p')); held = hold(x,y); drag(x-40,y+40); await arrived(); await until(atRest);
  show([]);
  check('the last session goes, and he still holds it',isShown(surface) && isPulled() && isMoved(-40,40) && $$('.p').length===4);
  letGo(held,x-40,y+40);
  check('it stays until he leaves',isShown(surface) && (put()==='bl,'+gaps('bl') || put()==='tr,'+gaps('tr')));
  await leave();
  check('and is gone then',!isShown(surface) && !last('hot').rects.length);
  const waking = more => show([thread('sow',[session('sow',more)]),...structuredClone(woods.slice(3))],{projects});
  waking({state:'running'}); await until(atRest);
  [x,y] = middle($('.p')); held = hold(x,y); drag(x+30,y-30); await arrived(); await until(atRest);
  waking({state:'needsYou',ask:{question:'Water?',answers:['Yes','No']}});
  check('one starts to need him, and it nods in his hand',isMoved(30,-30) && !!$('.dot') && (still || !!$('.bloom')));
  drag(x+50,y-50);
  check('and goes on following',isMoved(50,-50));
  letGo(held,x+50,y-50); await leave(); grow(); await until(atRest);

  // All four corners.
  for (const corner of ['tl','bl','br','tr']) {
    const left = corner[1]==='l', up = corner[0]==='b', is = (text,ok) => check(corner+': '+text,ok);
    // As if it hung at the top right: how far the near side of something is from the corner's side, and from the row's edge.
    const aside = r => left ? r.x-goal().x : goal().right-r.right, away = r => up ? goal().bottom-r.bottom : r.y-goal().y;
    const beside = () => $$('.note').map(box).sort((a,b) => away(a)-away(b)).every((r,i) => Math.abs(away(r)-goal().height-12-54*i)<.1 && Math.abs(aside(r))<.1 && isInPage(r));
    grow({here:'birch'});
    await carry(corner,40,50);
    is('put there',put()===corner+',40,50' && gaps(corner)==='40,50');
    is('the ring came along',ringed()==='birch');
    tracker.leave(); await until(atRest);
    const places = spots();
    let isPut = true, isIn = true;
    const watch = () => { isPut &&= spots()===places; isIn &&= isInPage(box(surface)); return atRest(); };
    is('the ring is with its project',ringed()==='birch');
    is('the row in order',$$('.p').map(p => p.dataset.pj).join()==='birch,cedar,fir,garden' && $$('.p').every((p,i,all) => !i || box(p).x===box(all[i-1]).x+49));
    grow({here:'cedar'}); await until(atRest);
    is('and goes along',ringed()==='cedar');

    // In the margin at its end, where no project is.
    tracker.pointer(left ? goal().x+2 : goal().right-2,middle(ring)[1]); await until(watch);
    is('the tools come out where there is room',tools().every(isShown) && goal().width===rowWidth(4)+80 && isAt(surface,goal()) && isHot() && aside(box($('.tuck')))===goal().width-45 && aside(box($('.find')))===goal().width-81 && gaps(corner)==='40,50');
    is('the arrow points to the edge',getComputedStyle($('.tuck svg')).rotate===(up ? '180deg' : 'none'));

    const tree = icon('garden'), [gx,gy] = middle(tree);
    tracker.leave(); await until(watch);
    point(tree); await until(() => $('.fan'));
    const fan = $('.fan'), paint = document.querySelector('.paint'), covers = (px,py) => document.elementsFromPoint(px,py).includes(paint);
    is('the colour starts at the icon',freeze(paint?.getAnimations()[0],0,() => covers(gx,gy) && covers(gx-49,gy)===still));
    if (up) is('the name stays with the photos while they come',still || freeze(surface.getAnimations().find(a => a.transitionProperty==='width'),60,() => box(surface).width<goal().width-20 && $('.name').offsetLeft===$('.fan').offsetLeft));
    is('the photos come out of the row',still || freeze(fan?.getAnimations()[0],0,() => Math.sign(new DOMMatrix(getComputedStyle(fan).transform).m42)===(up ? 1 : -1)));
    await until(watch); await until(atRest);
    is('they lie on the far side of the row, all of it inside',isAt(surface,goal()) && goal().height===(up ? 98 : 58)+fan?.offsetHeight && away(box(fan))===58 && box(fan).width===516 && $$('.photo').length===2 && isInPage(goal()) && gaps(corner)==='40,50');
    is('all of it is hot',isHot() && [tree,...$$('.hit,.ans button'),...tools(),$('.more')].every(isInHot));
    const isOnTop = () => isShown($('.name')) && box($('.name')).y===goal().y && box($('.name span')).x===goal().x+17 && Math.abs(box($('.name')).bottom-box($('.fan')).y)<1;
    if (up) is('the name in the upper left corner, over the photos',isOnTop() && isShown($('.more')) && box($('.name span')).right<box($('.more')).x && $('.more').offsetHeight===26);
    else is('the name at the far end of the row',isShown($('.name .more')) && goal().width-aside(box($('.name')))-box($('.name')).width===21 && box($('.name span')).x<box($('.more')).x && away(box($('.name')))===0);
    const backgroundImage = paint ? getComputedStyle(paint).backgroundImage : '', full = +[...backgroundImage.matchAll(/ (\d+)px/g)][1]?.[1];
    is('graphite behind the row, and all the colour behind what he reads',backgroundImage.includes('to top')===up && $$('.body b,.item p,.ans').filter(isShown).filter(n => box(n).height).every(n => away(box(n))>=full));

    // Past the other icons, on the way to a photo.
    const [tx,ty] = middle($$('.photo').at(left ? -1 : 0));
    for (let i=1; i<=30; i++) { tracker.pointer(gx+(tx-gx)*i/30,gy+(ty-gy)*i/30); await wait(16); }
    is('diagonal past icons',$('.fan')===fan && tree.ariaExpanded==='true');
    point(tree); tracker.pointer(gx-10,gy); point(icon('fir'));
    is('along the row the photos follow at once',icon('fir').ariaExpanded==='true');
    await until(watch); point(tree); await until(() => tree.ariaExpanded==='true'); await until(watch); await until(atRest);

    // More and less in it.
    const top = goal().height;
    $('.ans button')?.click();
    is('no lower after an answer',goal().height===top && gaps(corner)==='40,50');
    await undo();
    const removals = [2,1].map(n => { $(`.item:nth-child(${n}) .bin`)?.click(); return last('delete')?.action; });
    await leave();
    is('two notes on the far side of the row',$$('.note').length===2 && beside() && $$('.note .undo').every(n => isInHot(n) && document.elementFromPoint(...middle(n))===n));
    const [nx,ny] = middle(tree), note = hold(nx,ny);
    drag(nx+30,ny+30);
    const areIn = !$('.note');
    drag(nx,ny); letGo(note,nx,ny);
    is('they go in while he pulls, and come out where he lets go',areIn && $$('.note').length===2 && beside());
    await leave(); await openCard(icon('cedar')); await until(atRest);
    is('one photo has its name '+(up ? 'there too' : 'under the icons'),text('.name span')==='cedar' && (up ? isOnTop() : box($('.name span')).x===goal().x+17 && away(box($('.name')))===58 && away(box($('.fan')))===90));
    is('and beyond the photos',$$('.note').length===2 && beside() && goal().height>200 && spots()===places);
    const first = $$('.note .undo').sort((a,b) => away(box(a))-away(box(b)))[0];
    point(first); await arrived(); await wait(400);
    const rests = JSON.stringify(box(first));
    show([...woods.map(t => t.project==='cedar' ? thread('cedar',[session('cedar',{state:'needsYou',ask:{question:'Water? '.repeat(40),answers:['Yes','No']}})],'cedar') : t)],{projects,here:'cedar'});
    is('no note moves under his pointer',JSON.stringify(box(first))===rests && isShown($('.fan')) && $('.fan').scrollHeight>$('.fan').clientHeight && spots().includes(places.split(' ')[1]));
    tracker.pointer(...middle($('.fan'))); await arrived(); await until(atRest);
    is('and it takes the room when he leaves it',beside() && isInPage(goal()) && gaps(corner)==='40,50');
    await leave();
    for (const button of $$('.note .undo')) { await wait(520); button.click(); }
    grow({here:'cedar'});
    for (const action of removals) tracker.deleteEnded(action,{});
    await leave(); await until(atRest);
    is('the row is where it was',spots()===places && !$('.note'));

    // Find.
    $('.find')?.click(); await until(() => isShown(input())); await until(watch);
    is('Find on the far side of the row',isAt(surface,goal()) && away(box($('.finder')))===58 && box($('.finder')).height===goal().height-58 && goal().width===440 && isInPage(goal()) && document.activeElement===input());
    const field = box($('.head')).y, high = goal().height;
    is('its field next to the row',away(box($('.head')))===58);
    input().value = 'fir'; input().dispatchEvent(new Event('input',{bubbles:true}));
    await until(() => { isPut &&= box($('.head')).y===field; return watch(); });
    is('which stays while he types',goal().height<high && box($('.head')).y===field && $$('.rw').length===1);
    $('.find')?.click(); await until(watch); await until(() => !last('typing').on);

    // Tuck and back. Every icon flies to the collapsed one.
    await wait(520); $('.tuck')?.click();
    const flies = still || $$('.p').every(p => {
      const motion = p.getAnimations().find(a => a.transitionProperty==='transform');
      return motion && freeze(motion,motion.effect.getComputedTiming().endTime-.01,() => Math.abs(aside(box(p))+box(p).width/2-28)<1.6);
    });
    is('the icons fly into the collapsed one',flies);
    const delays = $$('.p').map(p => parseFloat(getComputedStyle(p).transitionDelay)*1000);
    is('the furthest first',still || (left ? delays : delays.reverse()).join()==='42,28,14,0');
    await turned(); await until(atRest);
    is('collapsed in its corner',gaps(corner)==='40,50' && goal().width===56 && isAt(few,goal()) && isAt(surface,goal()) && isHot());
    await wait(520); few.click(); await turned(); await until(atRest);
    is('and back where they were',spots()===places && ringed()==='cedar');
    is('no icon moved by 1 px in all this, and nothing left the page',isPut && isIn);

    // The photo flies home, and the ring goes along.
    await wait(520); await openCard(icon('fir')); await until(atRest);
    $('.hit')?.click();
    const flight = document.querySelector('body > .photo');
    is('the photo flies into its icon',still ? !flight : !!flight && freeze(flight.getAnimations()[0],329.9,() => middle(flight).every((at,axis) => Math.abs(at-middle(icon('fir'))[axis])<1)));
    await arrived(); await until(atRest); await until(() => !document.querySelector('body > .photo'));
    is('and the ring is there',ringed()==='fir' && last('open')?.id==='fir');
    end('open'); grow({here:'fir'}); await leave(); await until(atRest);
    // An icon comes at the far end, and Orca goes there.
    const more = {...pond,name:'willow'}, was = middle(ring).join();
    show([...woods,thread('willow',undefined,'willow')],{projects:[...projects,more],here:'willow'});
    const glides = still ? ringed()==='willow' : freeze(ring.getAnimations()[0],0,() => middle(ring).join()===was);
    is('the ring glides from where it was, also when the row grows',glides);
    await until(atRest);
    is('to the new one',ringed()==='willow' && gaps(corner)==='40,50');
    grow({here:'cedar',problem:"Can't read Orca"});
    const words = $('.problem');
    is('what is wrong stands beside the icons, inside',isShown(words) && aside(box(words))===9+rowWidth(4)-18 && isAt(surface,goal()) && words.scrollWidth<=words.clientWidth && isInPage(goal()));
    grow({here:'cedar'}); await until(atRest);
  }

  // In a lower corner what unfolds hangs from its lower edge. He rests on something in it, and a note takes room from it.
  {
    const under = at => document.elementFromPoint(...at)?.closest('button'), away = thread('fir',undefined,'fir');
    const many = id => asked(id,['Beans and a fence around them','Nothing until the ground is warm','Both of them, and a bench','Whatever is left in the shed','Ask again when it has rained'],{line:''});
    // Orca is slow, and he looks at something else before it refuses.
    const openAway = async () => { await openCard(icon('fir')); $('.hit').click(); await leave(); };
    show([many('sow'),many('beans'),away],{projects}); await carry('br',40,150); await leave();
    await openAway(); await openCard(icon('garden'));
    const answer = $$('.ans button')[1];
    answer.scrollIntoView({block:'nearest'}); await wait(50);
    let at = await restOn(answer);
    const wasAnswer = under(at)===answer;
    end('open','Orca is busy');
    const slid = under(at);
    press(...at);
    check('a note slides another answer there, and it takes no click',wasAnswer && slid!==answer && slid?.matches('.ans button') && !isShown($('.said')));
    await wait(520);
    press(...at);
    check('after half a second it does',text('.said span')===slid?.textContent);
    await undo(); await leave(); await until(() => !$('.note'),6000);

    show([...Array.from({length:14},(_,i) => thread('fern'+i)),away],{projects}); await leave();
    await openAway(); $('.find').click(); await arrived();
    const row = $$('.rw')[3];
    at = await restOn(row);
    const wasRow = under(at)===row;
    end('open','Orca is busy');
    const opened = count('open'), other = under(at);
    press(...at);
    check('and another row in Find, which opens nothing',wasRow && other!==row && other?.matches('.rw') && count('open')===opened && isShown(input()));
    await wait(520);
    if (!input()) { end('open'); $('.find').click(); await arrived(); }
    input().value = 'fern1'; input().dispatchEvent(new Event('input',{bubbles:true}));
    $('.rw').click();
    check('what he types moves it too, and takes a click at once',count('open')===opened+1 && last('open').id==='fern1');
    end('open'); await leave();

    // Swift's word that he has left the page has to lie outside, also with the shape in the very corner.
    grow(); await carry('tl',6,6); await leave(); await openCard(icon('garden'));
    const wasOpen = isShown($('.fan'));
    tracker.leave(); await until(() => !$('.fan'),1500);
    check('it closes when he leaves the page beside it',wasOpen && !$('.fan') && gaps('tl')==='6,6');
    tracker.pointer(innerWidth-9,innerHeight/2); await until(() => !$('.fan,.note'),6000); await leave();
  }

  // Collapsed at an edge, far from its corner, and a row that needs more than half the page.
  function input() { return $('.finder input'); }
  const forest = planted(...[...'abcdefghijkl'].map(letter => letter+'oak'));
  tracker.tuck(true); await turned();
  show([...threadsOf(forest),thread('b',undefined,'loak'),thread('c',undefined,'loak')],{projects:forest});
  for (const corner of ['tl','br']) {
    await carry(corner,innerWidth/2-28,40);
    check('collapsed in the middle, '+corner,gaps(corner)===[innerWidth/2-28,40].join());
    tracker.tuck(false); await turned(); await openCard($$('.p').at(-1)); await until(atRest);
    check('and the open row is inside the page, '+corner,isInPage(goal()) && isAt(surface,goal()) && $$('.item').length===2 && $$('.p').every(p => isInPage(box(p))) && box($('.name')).width>30);
    await leave(); tracker.tuck(true); await turned();
  }

  // The other display is smaller. The page itself can't get smaller here, so its body stands in for it.
  const sizes = ['innerWidth','innerHeight'].map(name => [name,Object.getOwnPropertyDescriptor(window,name)]);
  const makePage = (width,height) => {
    for (const [name,value] of [['innerWidth',width],['innerHeight',height]]) Object.defineProperty(window,name,{value,configurable:true});
    Object.assign(document.body.style,{position:'relative',width:width+'px',height:height+'px'});
    dispatchEvent(new Event('resize'));
  };
  grow(); tracker.tuck(false); await turned();
  await carry('bl',400,240); tracker.leave(); await until(atRest);
  const posted = count('place');
  makePage(900,420);
  check('a smaller page: the same corner, nothing outside',isAt(surface,goal()) && isInPage(goal()) && $('.shape.left.up') && atRest() && isHot());
  await openCard(icon('garden')); await until(atRest);
  check('also open',isInPage(goal()) && isAt(surface,goal()) && goal().width===516 && $('.fan').scrollHeight>$('.fan').clientHeight);
  for (const bin of $$('.bin').reverse()) bin.click();
  const lost = [last('delete')?.action-1,last('delete')?.action];
  await leave(); makePage(900,300); await openCard(icon('cedar')); await until(atRest);
  check('no room for photos beside two notes: both stay in reach',goal().height<=58+12 && isInPage(goal()) && $$('.note').length===2 && $$('.note').every(n => box(n).bottom<=goal().y-12) && $$('.note .undo').every(n => isInPage(box(n)) && isInHot(n)));
  tracker.tuck(true); await turned(); await arrived(); makePage(900,280);
  check('tucked away they go along when the page gets smaller',$$('.note').length===2 && $$('.note').map(box).sort((a,b) => b.y-a.y).every((r,i) => r.bottom===goal().y-12-54*i && isInPage(r)));
  tracker.tuck(false); await turned(); makePage(900,300);
  for (const button of $$('.note .undo')) { await wait(520); button.click(); }
  grow(); for (const action of lost) tracker.deleteEnded(action,{});
  await leave(); tracker.tuck(true); await turned(); makePage(300,200);
  check('and collapsed on a tiny one',isInPage(goal()) && isAt(few,goal()));
  for (const [name,descriptor] of sizes) Object.defineProperty(window,name,descriptor);
  document.body.removeAttribute('style'); dispatchEvent(new Event('resize'));
  tracker.tuck(false); await turned(); await until(atRest);
  check('back on the big one it is where he had put it',gaps('bl')==='400,240' && count('place')===posted);

  show([thread('x',[session('x',{open:false})])]); await until(atRest);
  const bare = goal();
  [x,y] = [bare.x+4,bare.y+29]; pull(x,y,x+10,y-10);
  check('the two tools alone can be moved too',goal().width===98 && tools().every(isShown) && gaps('bl')==='410,250');
  await leave(); show([]);
  check('nothing to see, nothing hot',!isShown(surface) && !last('hot').rects.length && last('room').width===1);

  // The page once more, as after a restart, with a place that can't be.
  for (const icon of $$('.p')) icon.remove();
  for (const name of ['shape.js','row.js']) await new Promise(done => { const script = document.createElement('script'); script.src = name; script.onload = done; document.body.append(script); });
  tracker.place({corner:'bl',x:-123,y:-40}); grow();
  check('a saved place off the page heals',gaps('bl')==='6,30' && isAt(surface,goal()) && isInPage(goal()));
  // ---- part popup
  // The page's own time, which a check can move on. Only the timer at the end of the first second really waits.
  const real = performance.now.bind(performance);
  let ahead = 0;
  performance.now = () => real()+ahead;
  const later = () => { ahead += 1000; };
  const rest = [thread('moss'),thread('fern',undefined,'pond')];
  // Each a minute after the one before, since the next part is about that.
  const announce = (...fresh) => { ahead += 61000; tracker.announce({fresh,seen:[],when:'now'}); };
  // It runs, then it asks, and Swift says that this is new.
  const comes = (id,more,project) => {
    show([thread(id,[runs(id)],project),...rest]);
    show([thread(id,[asks(id,more)],project),...rest]);
    announce(id);
  };
  const icon = name => $(`.p[data-pj=${name}]`);
  const buttons = () => $$('.ans button').map(b => b.textContent).join('|');
  // The row as it was before the card, without the tools that come out with it.
  const isRowHot = () => {
    const [r,...others] = last('hot').rects;
    return !others.length && r.width===rowWidth($$('.p').length) && r.height===58 && $$('.p').every(isInHot) && ![$('.tuck'),$('.find')].some(isInHot);
  };
  // Everything is at its place, and only the clock still runs. The red ring around the icon takes longest, and no check here is about it.
  const landed = async () => { for (const a of $('.bloom')?.getAnimations() ?? []) a.finish(); await until(() => document.getAnimations().every(a => a===clock())); await wait(20); };
  const skipTo = ms => { if (clock()) clock().currentTime = ms; };
  const fold = async () => { skipTo(7999); await until(() => !$('.fan')); tracker.leave(); await landed(); };
  const outside = () => tracker.pointer(40,innerHeight-40);

  comes('oak');
  check('it opens by itself',isPopped() && $$('.fan .item').length===1 && text('.q')==='Water the oak?' && buttons()==='⌃⌥1Yes|⌃⌥2No' && keys()===2 && !count('typing') && !!icon('garden').querySelector('.dot'));
  check('only the one that asks',titles().join()==='Title oak' && goal().width===334 && !isShown($('.more')) && text('.name span')==='garden');
  const photo = $('.photo'), growth = photo.getAnimations()[0], beginning = () => middle(photo).every((at,axis) => Math.abs(at-middle(icon('garden'))[axis])<1) && box(photo).width<44;
  if (still) check('with Reduce Motion it only fades, in 100 ms',!growth && $('.fan').getAnimations()[0]?.effect.getTiming().duration===100
    && document.getAnimations().every(a => a===clock() || a.effect.getKeyframes().every(k => !['transform','clipPath','scale'].some(name => name in k))));
  else {
    growth.pause(); growth.currentTime = 0;
    check('the photo grows out of its icon, and is to be seen there',beginning() && growth.effect.getTiming().duration===520 && getComputedStyle($('.fan')).overflowY==='visible');
    growth.play();
    const late = ['.name','.body','.q','.ans','.clock'].map(part => $(part).getAnimations().find(a => a.effect.getTiming().duration===380)?.effect.getTiming().delay);
    check('the words follow one after the other',late.join()==='150,200,250,300,350');
    check('the colour takes as long as the photo',document.querySelector('.paint').getAnimations()[0]?.effect.getTiming().duration===520);
  }
  await landed();
  check('then it can scroll like any card',getComputedStyle($('.fan')).overflowY==='auto' && isAt(surface,goal()));
  const type = selector => getComputedStyle($(selector)), large = selector => parseFloat(type(selector).fontSize);
  check('the question is what he reads first',large('.q')===19 && type('.q').fontWeight==='700' && large('.cover span')<19);
  check('a thin line under the answers',$('.clock').offsetHeight===3 && box($('.clock')).y===box($('.ans')).bottom+13);
  check('the answers are 44 px high',$$('.ans button').length===2 && $$('.ans button').every(b => box(b).height===44));
  clock().pause(); skipTo(4000);
  check('it runs out to the left, and stands still with Reduce Motion',Math.abs(box($('.clock')).width/$('.clock').offsetWidth-(still ? 1 : .5))<.01 && box($('.clock')).x===box($('.ans')).x);
  clock().play();
  tracker.leave(); outside(); await wait(480);
  check('nothing closes it but its clock',isPopped() && pace()==='running');
  skipTo(7990); await until(() => !$('.fan'),1000);
  check('that does',!$('.fan') && !!icon('garden').querySelector('.dot') && keys()===0 && (still || !!document.querySelector('.flying')));
  check('its title keeps its size on the way',still || getComputedStyle(document.querySelector('.flying .cover')).fontSize==='17px');
  await fold();
  check('and it is as before',goal().height===58 && !$('.note') && last('room').height===108 && isHot());

  comes('oak',{picture:testIcon});
  check('a new number with every card',keys()===2 && sent.filter(m => m.type==='keys').map(m => m.card).join()==='1,1,2');
  check('with a photo its title is small',large('.body b')===15 && type('.body b').opacity==='0.86' && type('.body b').fontWeight==='500' && box($('.q')).y>=box($('.body')).bottom);
  await fold();

  // The pointer lay there before the card came.
  tracker.pointer(innerWidth-100,250); comes('ash'); await landed();
  check('a pointer that only lies there does not stop the clock',pace()==='running' && !$('.item.hover'));
  tracker.pointer(innerWidth-101,250);
  check('the pointer on the card stops it',pace()==='paused');
  await clock().ready;
  const time = clock().currentTime;
  show([thread('ash',[asks('ash')]),...rest]); await wait(60);
  check('also when a state comes',pace()==='paused' && clock().currentTime===time);
  point(icon('garden'));
  check('and on the row',pace()==='paused');
  await wait(250);
  check('its own icon does nothing',isPopped() && titles().join()==='Title ash');
  outside();
  check('it goes on from there when he leaves',pace()==='running' && clock().currentTime-time<60);

  // On the way to the menu bar.
  const {card:number} = last('keys');
  point(icon('pond')); await wait(40); outside(); await wait(150);
  check('an icon he only crosses changes nothing',isPopped() && titles().join()==='Title ash' && card()===number);
  point(icon('pond')); check('nor one he has just reached',isPopped());
  await wait(140);
  check('another icon after a rest',$('.fan') && !isPopped() && titles().join()==='Title fern' && !$('.clock,kbd') && keys()===0);
  await arrived(); await leave();
  check('that card closes as always',!$('.fan'));

  const start = real(); comes('birch');
  check('the first second is his: only the icons are hot',isRowHot() && keys()===2);
  tracker.press(1,card()); $('.ans button')?.click(); $('.hit')?.click();
  check('and neither a shortcut nor a click counts',isPopped() && !$('.note') && !last('open'));
  await until(isHot,2000);
  check('after that all of it is hot',isHot() && real()-start>=1000);
  tracker.press(1,card()-1); tracker.press(3,card()); tracker.press(1);
  check('a press for another card does nothing',isPopped() && !$('.note'));
  tracker.press(1,card());
  check('an answer folds it',!$('.fan') && notes()==='Sending: Yes' && isShown($('.note .undo')) && keys()===0);
  await fold();
  check('with Undo under the row',hangsUnder() && goal().height===58);
  tracker.press(1,card());
  check('and the shortcut is over',notes()==='Sending: Yes');
  later(); $('.undo')?.click();
  check('Undo takes it back',!$('.note') && !!icon('garden').querySelector('.dot') && !last('answer'));

  // A click that is meant for his app, where the tools come out with the card.
  for (const [tool,type] of [['.find','typing'],['.tuck','tuck']]) {
    const were = count(type);
    comes('birch'); await wait(300);
    press(...middle($(tool)));
    check('it does nothing there: '+tool,isPopped() && count(type)===were);
    tracker.stopTyping(); tracker.tuck(false); await turned(); await fold(); later();
  }
  const opens = count('open');
  comes('birch'); await wait(300);
  press(...middle(icon('pond')));
  check('another icon takes a click also then',count('open')===opens+1 && last('open').id==='fern');
  end('open'); await fold();

  // Two sessions of one thread ask, and the older one is new.
  const bed = (...sessions) => show([thread('bed',sessions),...rest]);
  bed(runs('rose'),asks('lily')); bed(asks('rose'),asks('lily')); announce('rose');
  check('the older session of a thread',isPopped() && text('.q')==='Water the rose?' && titles().join()==='Title rose');
  bed(asks('rose'),asks('lily'));
  check('and it stays that one',text('.q')==='Water the rose?');
  later(); tracker.press(2,card()); await fold();
  bed(asks('rose'),runs('lily')); bed(asks('rose'),asks('lily')); announce('lily'); later(); tracker.press(1,card());
  check('its answer goes to it',count('answer')===1 && last('answer').id==='rose' && last('answer').text==='No' && last('answer').ask==='rose1');
  end('answer'); later(); $('.undo')?.click(); await fold(); await until(() => !$('.note'));

  // The next look at the sessions can group them in another way.
  for (const [who,left] of [['another one that asks',[thread('bed',[asks('lily')])]],['nobody',[]]]) {
    bed(runs('rose'),asks('lily')); bed(asks('rose'),asks('lily')); announce('rose'); later();
    const was = isPopped(), number = card();
    show([...left,thread('rose',[asks('rose')]),...rest]);
    check('it folds when its session leaves the thread, with '+who+' left there',was && !$('.fan') && keys()===0);
    later(); tracker.press(1,number);
    check('and the shortcut answers nobody then, with '+who,!$('.note'));
    later(); $('.undo')?.click(); await fold();
  }

  comes('elm',{ask:{question:'Which one?',answers:['Oak','Elm','Fir']}});
  check('three answers',buttons()==='⌃⌥1Oak|⌃⌥2Elm|⌃⌥3Fir' && keys()===3);
  const whole = [$('kbd').offsetWidth,$('kbd').offsetHeight].join();
  later(); tracker.press(3,card());
  check('the third one too',notes()==='Sending: Fir');
  later(); $('.undo')?.click(); await fold();
  comes('elm',{ask:{question:'Which one?',answers:['Oak','Elm','Fir']}});
  const tops = $$('.ans button').map(b => b.offsetTop);
  check('three answers of three letters fit on one line',tops.length===3 && new Set(tops).size===1);
  await fold();
  for (const answers of [['Ship it','Wait'],['Add them','Not yet']]) {
    comes('elm',{ask:{question:'And now?',answers}});
    check('on one line, 44 px high and whole: '+answers.join(),new Set($$('.ans button').map(b => b.offsetTop)).size===1 && $$('.ans button').every(b => box(b).height===44 && b.scrollWidth<=b.clientWidth));
    await fold();
  }
  comes('elm',{ask:{question:'Which one?',answers:['Oak','Elm','Fir','Ash']}});
  check('at most three',buttons()==='⌃⌥1Oak|⌃⌥2Elm|⌃⌥3Fir|Ash' && keys()===3);
  await fold();
  comes('elm',{ask:{question:'What now?',answers:['Put the whole thing live now and tell everybody about it','No']}});
  check('a long answer leaves its shortcut whole',$('.ans button').offsetHeight>45 && [$('kbd').offsetWidth,$('kbd').offsetHeight].join()===whole);
  await fold();
  comes('elm',{app:'Zed'});
  check('one button outside Orca',buttons()==='⌃⌥1Open in Zed' && keys()===1);
  later(); tracker.press(1,card());
  check('and it opens the session',last('open')?.id==='elm' && !$('.fan') && keys()===0);
  show([thread('elm',[asks('elm')]),thread('yew',[runs('yew')]),...rest]); show([thread('elm',[asks('elm')]),thread('yew',[asks('yew')]),...rest]); announce('yew');
  check('no card while that click is still carried out',!$('.fan'));
  end('open'); await fold();
  comes('elm',{app:'Zed',answerTo:'t1'});
  check('outside Orca with a target it has its answers',buttons()==='⌃⌥1Yes|⌃⌥2No' && keys()===2 && text('.in')==='in Zed');
  later(); tracker.press(2,card());
  check('and a shortcut answers',!$('.fan') && notes()==='Sending: No' && isShown($('.note .undo')));
  later(); $('.undo')?.click(); await fold();
  comes('elm',{app:'Zed',answerTo:'t1'}); await landed(); later();
  const visited = count('open');
  show([thread('elm',[asks('elm',{app:'Zed'})]),...rest]); tracker.press(1,card());
  check('without its target the card stays, and takes no shortcut at once',isPopped() && buttons()==='⌃⌥1Open in Zed' && keys()===1 && count('open')===visited);
  await fold();
  comes('elm',{app:''});
  check('none in an app that is not known',isPopped() && !buttons() && keys()===0);
  await fold();

  const atMenu = {atMenu:true,ask:undefined};
  comes('fir',atMenu);
  check('a menu',text('.q')==='Waiting at a menu' && buttons()==='⌃⌥1Open in Orca' && keys()===1);
  later(); tracker.press(1,card());
  check('opens in Orca',last('open').id==='fir'); end('open'); await fold();
  tracker.pointer(innerWidth-300,300); await openCard(icon('garden'));
  check('a card he opens himself has none there, nor shortcuts',text('.q')==='Waiting at a menu' && !buttons() && !$('kbd,.clock') && keys()===0);
  await leave();
  comes('fir',{...atMenu,app:'Warp'});
  check('a menu in another app',buttons()==='⌃⌥1Open in Warp');
  later();
  $('.item')?.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true}));
  check('his right-click menu stops the clock too',last('menu')?.name==='Title fir' && pace()==='paused');
  tracker.menuEnded(false); outside();
  check('until it is gone',isPopped() && pace()==='running');
  await fold();
  // Its working session is one he has to say yes to before it goes.
  comes('fir',{...atMenu,working:true}); later();
  const deletes = count('delete');
  $('.bin')?.click();
  check('the shortcuts never say yes to a removal',buttons()==='Yes, remove|Keep it' && keys()===0 && pace()==='paused');
  tracker.press(1,card());
  check('nor to one from before',count('delete')===deletes && isPopped());
  later(); $$('.ans button')[1]?.click();
  check('he keeps it and all is back',buttons()==='⌃⌥1Open in Orca' && keys()===1 && pace()==='running');
  later(); $('.bin')?.click(); later(); $('.ans button')?.click();
  check('a removal ends the card',!$('.fan') && count('delete')===deletes+1 && notes()==='Removed “Title fir”' && keys()===0);
  later(); $('.undo')?.click(); tracker.deleteEnded(last('delete').action,{}); await fold();

  // An Undo from before brings another session of the project back.
  show([thread('oak',[runs('oak')]),...rest]); await openCard(icon('garden')); later();
  $('.item[data-thread=moss] .bin')?.click(); await leave();
  show([thread('oak',[asks('oak')]),...rest]); announce('oak'); later(); $('.note .undo')?.click();
  show([thread('oak',[asks('oak')]),...rest]); tracker.deleteEnded(last('delete').action,{});
  check('it stays the card of one session',isPopped() && titles().join()==='Title oak' && !isShown($('.more')));
  await fold();

  const typings = count('typing');
  comes('reed',{ask:{question:'Which reed?',answers:[]}});
  check('no ready answers',buttons()==='⌃⌥1Say anything|Send' && keys()===1 && count('typing')===typings);
  later(); tracker.press(1,card());
  check('the shortcut puts his cursor there',last('typing')?.on===true && document.activeElement===$('.ans input') && pace()==='paused' && keys()===0);
  outside(); await wait(400);
  check('while he writes it waits',isPopped() && pace()==='paused' && !!$('.ans input'));
  key('Escape'); key('Escape','keyup');
  check('Escape gives the keyboard back, and the clock goes on',last('typing').on===false && isPopped() && pace()==='running' && keys()===1);
  tracker.press(1,card());
  check('and the shortcut counts again at once',!!$('.ans input') && last('typing').on===true);
  if (!$('.ans input')) { later(); tracker.press(1,card()); }
  $('.ans input').value = 'The tall one'; key('Enter'); key('Enter','keyup');
  check('what he writes folds it too',!$('.fan') && notes()==='Sending: The tall one' && last('typing').on===false);
  later(); $('.undo')?.click(); await fold();

  // A shortcut can't hit another button because something has moved. Only other answers hold it back.
  comes('pine'); await landed(); later();
  show([thread('pine',[asks('pine',{page:'trees'})]),...rest]); tracker.press(1,card());
  check('a shortcut counts right after the layout has changed',!$('.fan') && notes()==='Sending: Yes');
  later(); $('.undo')?.click(); await fold();
  comes('pine'); await landed(); later();
  const before = count('open');
  show([thread('pine',[asks('pine',{app:'Zed'})]),...rest]); tracker.press(1,card());
  check('but not right after the answers have',isPopped() && buttons()==='⌃⌥1Open in Zed' && count('open')===before);
  later(); tracker.press(1,card());
  check('a moment later it does',count('open')===before+1 && last('open').id==='pine');
  end('open'); await fold();

  // A state in the middle of the opening.
  for (const ms of [0,80,300]) {
    comes('plum'); await wait(ms);
    check('after '+ms+' ms the same question restarts nothing',leavesMotion(() => show([thread('plum',[asks('plum')]),...rest])) && isPopped());
    await landed();
    check('and the card gets there, after '+ms+' ms',isPopped() && isAt(surface,goal()) && box($('.photo')).width===310 && box($('.photo')).y===goal().y+90+4 && keys()===2);
    await fold();
    comes('plum'); await wait(ms);
    show([thread('plum',[runs('plum')]),...rest]);
    check('after '+ms+' ms it folds without its question',!$('.fan') && keys()===0);
    tracker.leave(); await landed();
    check('and leaves nothing behind, after '+ms+' ms',!document.querySelector('.fan,.paint,.flying,.clock') && isAt(surface,goal()) && goal().height===58 && isHot() && last('room').height===108);
  }

  comes('sage'); await landed();
  show([thread('sage',[asks('sage',{title:'Other title',reply:'woken'})]),...rest]);
  check('the same words in another reply leave it open',isPopped() && titles().join()==='Other title');
  show([thread('sage',[runs('sage')]),...rest]);
  check('the question is gone',!$('.fan') && keys()===0);
  await fold();
  comes('sage'); await landed();
  show([thread('sage',[asks('sage',{reply:'other',ask:{question:'Cut the sage?',answers:['Yes','No']}})]),...rest]);
  check('another question is not this card',!$('.fan') && keys()===0);
  announce('sage');
  check('it has one of its own',isPopped() && text('.q')==='Cut the sage?' && isRowHot());
  await fold();
  comes('sage'); await landed(); show(rest);
  check('and a session that is gone takes its card along',!$('.fan') && keys()===0);
  await fold();

  // What he has under way.
  const quiet = what => { show([thread('dill',[runs('dill')]),...rest]); show([thread('dill',[asks('dill')]),...rest]); announce('dill'); check('only a dot '+what,!isPopped() && !!icon('garden').querySelector('.dot')); };
  point(icon('garden')); quiet('while he points at the row'); tracker.leave(); await arrived();
  await openCard(icon('pond')); quiet('while he has a card open'); await leave();
  $('.find')?.click(); quiet('while Find is open'); $('.find')?.click(); tracker.leave(); await arrived();
  comes('oak'); later(); tracker.press(1,card()); await landed(); point($('.note'));
  quiet('while he points at a note'); tracker.leave(); later(); $('.undo')?.click(); await landed();
  // `later` comes last and each has its own minute, or something else would keep the card away.
  for (const when of ['never','later']) {
    show([thread('dill',[runs('dill')]),...rest]); show([thread('dill',[asks('dill')]),...rest]); ahead += 61000; tracker.announce({fresh:['dill'],seen:[],when});
    check('none with '+when,!$('.fan'));
  }

  // The switch in the menu acts at once.
  const switchOff = () => tracker.announce({fresh:[],seen:[],when:'never'});
  comes('teal'); later(); const teal = card();
  switchOff();
  check('switched off it folds',!$('.fan') && keys()===0 && card()===teal && !!icon('garden').querySelector('.dot'));
  tracker.press(1,teal);
  check('and the shortcut is over then',!$('.note'));
  await fold();
  comes('teal');
  const wasEarly = isPopped() && isRowHot();
  switchOff();
  check('also in its first second',wasEarly && !$('.fan') && keys()===0 && !!icon('garden').querySelector('.dot'));
  await fold();
  check('and the end of that second brings nothing back',await wait(1100).then(() => !$('.fan') && goal().height===58 && isHot()));
  comes('teal',{ask:{question:'Which teal?',answers:[]}}); later(); tracker.press(1,card());
  const wasWriting = last('typing').on;
  switchOff(); await landed();
  check('also while he writes, and the keyboard goes back',wasWriting && !$('.fan') && last('typing').on===false && keys()===0);
  await fold();
  comes('teal'); later(); tracker.press(1,card()); switchOff(); later();
  const taken = count('keys');
  $('.undo')?.click();
  check('Undo only cancels while it is off',!$('.fan') && !$('.note') && count('keys')===taken && !!icon('garden').querySelector('.dot'));
  await fold(); await openCard(icon('garden')); switchOff();
  check('a card he opened himself stays',!!$('.fan') && !isPopped() && titles().includes('Title teal') && count('keys')===taken);
  await leave();

  // Each ends it for good. Swift names a question only once.
  const ends = [
    ['pull',() => pullByIcon(innerWidth-260,200,false),() => { tracker.drop(); pullByIcon(innerWidth-14-rowWidth($$('.p').length)+29,35); }],
    ['tuck',() => tracker.tuck(true),() => tracker.tuck(false)],
    ['grey',() => show([thread('rue',[asks('rue')]),...rest],{problem:"Can't read Orca"}),() => show([thread('rue',[asks('rue')]),...rest])]
  ];
  for (const [what,act,back] of ends) {
    comes('rue');
    const was = isPopped();
    act();
    check(what+' ends it',was && !$('.fan') && keys()===0);
    announce('rue');
    check('no card meanwhile: '+what,!$('.fan'));
    back(); await turned(); tracker.leave(); await landed();
    announce();
    check('nor afterwards: '+what,!$('.fan') && keys()===0 && goal().right===innerWidth-14);
  }

  // He answers with the pointer at rest on its icon.
  comes('oak'); await landed(); point(icon('garden')); later(); tracker.press(1,card()); await landed(); await wait(200);
  check('nothing unfolds under a pointer that rests',!$('.fan') && notes()==='Sending: Yes');
  tracker.leave(); later(); $('.undo')?.click(); await arrived();

  for (const [corner,x,y] of [['tl',0,0],['bl',0,innerHeight],['br',innerWidth,innerHeight],['tr',innerWidth,0]]) {
    pullByIcon(x,y); tracker.leave(); await arrived();
    const resting = goal();
    comes('oak',{picture:testIcon});
    check(corner+': only the icons are hot at first',isRowHot() && JSON.stringify(last('hot').rects[0])===JSON.stringify(resting));
    const from = $('.photo'), begins = from.getAnimations()[0], way = corner[0]==='b' ? -16 : 16;
    if (begins) { begins.pause(); begins.currentTime = 0; }
    check(corner+': out of its icon',still ? !begins : middle(from).every((at,axis) => Math.abs(at-middle(icon('garden'))[axis])<1));
    check(corner+': the words come towards the row',still || new DOMMatrix(getComputedStyle($('.q')).transform).m42===way);
    begins?.play();
    await landed();
    const r = goal();
    check(corner+': inside the page, and the clock runs',!!$('.shape.up')===(corner[0]==='b') && !!$('.shape.left')===(corner[1]==='l') && isInPage(r) && isAt(surface,r) && pace()==='running' && box($('.clock')).bottom<box($('.fan')).bottom);
    await fold();
    check(corner+': and back',isAt(surface,resting) && !$('.fan'));
  }
  await leave();

  // With space on both sides it opens around the icons, and nothing of it still has to find the middle.
  for (const [corner,x] of [['tr',innerWidth/2+10],['tl',innerWidth/2-70]]) {
    pullByIcon(x,80); tracker.leave(); await arrived();
    const at = box($('.icons')), centre = at.x+at.width/2;
    const isAround = () => isAt($('.icons'),at) && ['.fan','.q','.ans','.clock'].every(part => Math.abs(box($(part)).x+$(part).offsetWidth/2-centre)<1);
    comes('oak',{picture:testIcon});
    check(corner+': it opens in its place, in the middle of the page too',isPopped() && !!$('.shape.left')===(corner==='tl') && throughout(isAround));
    await landed();
    check(corner+': and it is there at the end',isAround() && Math.abs(middle(surface)[0]-centre)<1);
    await fold();
  }
  // ---- part queue
  // The page's own time, which a check can move on: the minute, the 5 s after a call and the first second are read from it.
  const real = performance.now.bind(performance);
  let ahead = 0;
  performance.now = () => real()+ahead;
  const later = (seconds=1) => { ahead += 1000*seconds; };
  // The 5 s of an Undo and of a note and the 1.5 s of a "Sent" are timers. The part `answers` measures them, and here what starts them can make them short.
  const timer = window.setTimeout;
  let isShort = false;
  window.setTimeout = (act,ms) => timer(act,isShort && ms>=1500 ? 100 : ms);
  const shortly = act => { isShort = true; act(); isShort = false; };
  const home = {oak:'garden',elm:'garden',ash:'pond',fir:'meadow',reed:'yard'}, projects = [...sample.projects,...planted('meadow','yard')];
  // Who is there and what it does. Each has a thread of its own.
  let all = Object.fromEntries(['oak','elm','ash','fir'].map(id => [id,runs(id)])), waits = 0;
  const set = (changes={},more={}) => { all = {...all,...changes}; show(Object.keys(all).filter(id => all[id]).map(id => thread(id,[all[id]],home[id])),{projects,...more}); };
  const says = (when,fresh=[],seen=[]) => tracker.announce({fresh,seen,when});
  // They run, then they ask, one after the other, and Swift says that this is new.
  const come = (ids,{when='now',seen=[],...more}={}) => {
    set(Object.fromEntries(ids.map(id => [id,runs(id)])));
    set(Object.fromEntries(ids.map(id => [id,asks(id,{since:++waits,...more})])));
    says(when,ids,seen);
  };
  const icon = id => $(`.p[data-pj=${home[id]}]`), hasDot = id => !!icon(id)?.querySelector('.dot');
  const who = () => isPopped() ? $('.item').dataset.thread : '';
  const others = () => $('.more').hidden ? '' : text('.more');
  const isDot = (...ids) => !$('.fan') && ids.every(hasDot);
  // Everything is at its place, and only the time of the card and of an Undo still runs.
  const landed = async () => {
    for (const node of $$('.bloom')) for (const a of node.getAnimations()) a.finish();
    await until(() => document.getAnimations().every(a => a.effect.target.matches('.clock,.time')));
    await wait(20);
  };
  const fold = async () => { if (clock()) clock().currentTime = 7999; await until(() => !$('.fan')); tracker.leave(); await landed(); };
  // Each a second after the one before, so none is in the card's first.
  const push = n => { later(); tracker.press(n,card()); };
  const click = selector => { later(); $(selector)?.click(); };
  // Nobody asks, nothing is open or on its way, and the last card is more than a minute ago. Only what went wrong may still hang there.
  const anew = async () => {
    click('.undo'); tracker.hold(false);
    shortly(() => { for (const {type,action} of [...sent]) if (type==='answer' || type==='open') tracker.actionEnded(action,null); });
    set({oak:runs('oak'),elm:runs('elm'),ash:runs('ash'),fir:runs('fir'),reed:null});
    tracker.leave(); says('never'); later(61);
    await until(() => !/Sending|Sent/.test(notes())); await landed();
  };
  const typed = 'Something is typed there already';
  // The last answers on their way, first to last. Each is told how it went.
  const onTheirWay = n => sent.filter(m => m.type==='answer').slice(-n).map(({action}) => message => tracker.actionEnded(action,message));

  await anew();
  // One per minute.
  {
    come(['oak']);
    const opened = performance.now(), at = seconds => { ahead += opened+1000*seconds-performance.now(); };
    check('the first one opens its card',who()==='oak' && !others());
    await fold();
    at(59); come(['ash']);
    check('a second one within the minute is only a dot',isDot('ash'));
    at(61); says('now');
    check('also once the minute is over',isDot('ash'));
    come(['fir']);
    check('a new one then opens its card',who()==='fir' && !others());
  }

  // A call, a game, or a locked screen.
  await anew(); come(['oak'],{when:'later'}); later(3); come(['ash'],{when:'later'});
  check('in a call nothing opens',isDot('oak','ash'));
  later(4); says('now');
  check('nor 4 s after it',isDot('oak','ash'));
  later(2); says('now');
  check('6 s after it the one that waits longest opens, and the other one counts',who()==='oak' && others()==='1 more');
  await anew(); come(['oak'],{when:'later'}); come(['ash'],{when:'later'}); set({oak:runs('oak')}); later(6); says('now');
  check('one he has answered by then is out',who()==='ash' && !others());
  await anew(); come(['oak']); come(['ash'],{when:'later'});
  check('one that comes in a call does not count on the open card',who()==='oak' && !others());
  await fold(); later(61); says('later'); says('now');
  check('it waits for the call',isDot('ash'));
  later(6); says('now');
  check('and opens a card of its own when that and the minute are over',who()==='ash' && !others());
  await anew(); come(['oak']); come(['ash'],{when:'later'}); later(6); says('now');
  check('or counts on the card that is still open',who()==='oak' && others()==='1 more');
  await anew(); come(['oak']); come(['ash'],{when:'later'}); await fold(); later(6); says('now');
  check('a call that ends within the minute leaves a dot',isDot('ash'));
  later(61); says('now');
  check('for good',isDot('ash'));

  // In front of him, switched off, tucked away, grey.
  await anew(); come(['oak'],{seen:['oak']});
  check('none for the session in front of him',isDot('oak'));
  says('now');
  check('nor when he has gone on from there',isDot('oak'));
  come(['ash','fir'],{seen:['ash']});
  check('it keeps no other one back, and does not count there',who()==='fir' && !others());
  await anew(); come(['oak'],{when:'later'}); says('later',[],['oak']); later(6); says('now');
  check('nor for one he has seen while it waited',isDot('oak'));
  await anew(); come(['oak'],{when:'never'});
  check('none while it is switched off',isDot('oak'));
  says('now');
  check('nor when he switches it on',isDot('oak'));
  const hides = [
    ['switched off',() => says('never'),() => {}],
    ['tucked away',() => tracker.tuck(true),() => tracker.tuck(false)],
    ['grey',() => set({},{problem:"Can't read Orca"}),() => set()]
  ];
  for (const [what,act,back] of hides) {
    await anew(); come(['oak'],{when:'later'}); act(); says(what==='switched off' ? 'never' : 'now',['ash']); await turned();
    check('nothing opens: '+what,!$('.fan'));
    back(); await turned(); later(6); says('now');
    check('nor afterwards, also what waited before: '+what,isDot('oak'));
    come(['fir']);
    check('but the next new one does: '+what,who()==='fir' && !others());
  }
  await anew(); come(['oak'],{when:'later'});
  tracker.tuck(true); await turned(); tracker.tuck(false); await turned(); later(6); says('now');
  check('tucked and back between passes, a waiting question stays a dot',isDot('oak'));

  // He is using the row.
  const uses = [
    ['he points at it',() => point(icon('ash')),() => {}],
    ['he has a card open',() => openCard(icon('ash')),leave],
    ['Find is open',() => $('.find').click(),() => click('.find')],
    ['he pulls it',() => pullByIcon(innerWidth-260,200,false),() => { tracker.drop(); pullByIcon(innerWidth-14-rowWidth($$('.p').length)+29,35); }],
    ['a click of his is carried out',() => icon('ash').click(),() => end('open')]
  ];
  for (const [what,act,back] of uses) {
    await anew(); await act(); come(['oak']);
    check('only a dot while '+what,!isPopped() && hasDot('oak'));
    await back(); tracker.leave(); await landed(); says('now');
    check('and none after that: '+what,isDot('oak'));
  }

  // The button with the others.
  await anew(); come(['oak']); come(['fir'],{since:waits+9}); come(['ash'],{since:waits+3});
  check('two that come while it is open',who()==='oak' && others()==='2 more' && $('.more').title==='2 more, show the next' && $('.more').ariaLabel===$('.more').title);
  $('.more')?.click();
  check('the button takes no click in the first second',who()==='oak');
  await landed();
  check('it is there to be seen and clicked',isShown($('.more')) && box($('.more')).right<=box($('.photo')).right);
  const shown = card();
  click('.more');
  check('it shows the one that waits longest',who()==='ash' && text('.q')==='Water the ash?' && others()==='2 more' && card()===shown+1 && keys()===2 && pace()==='running');
  click('.more'); const third = who();
  click('.more');
  check('and goes round',third==='fir' && who()==='oak' && others()==='2 more');
  click('.more'); come(['elm'],{since:waits+9});
  check('another one comes in the middle of that',who()==='ash' && others()==='3 more');
  click('.more'); click('.more');
  check('its turn is before the first one again',who()==='elm');
  set({ash:runs('ash')});
  check('one he has answered in its app is out',who()==='elm' && others()==='2 more');
  await fold(); later(61); says('now');
  check('when it folds they are dots',isDot('oak','fir') && !isShown($('.more')));
  await anew(); come(['oak','ash']); set({oak:runs('oak')});
  check('answered in its app the card folds, also with another one that waits',isDot('ash') && keys()===0);
  await anew(); come(['oak','ash','fir'],{since:5}); const turns = [who()];
  for (let i=0; i<3; i++) { click('.more'); turns.push(who()); }
  check('three that ask since the same moment all have their turn',new Set(turns).size===3 && turns[3]===turns[0]);
  await anew(); set({ash:asks('ash',{since:1})}); come(['oak']); come(['fir']);
  check('an old question does not count',who()==='oak' && others()==='1 more');
  click('.more');
  check('nor does it have a turn',who()==='fir' && others()==='1 more');

  // After an answer.
  await anew(); come(['oak','ash']);
  check('two at once',who()==='oak' && others()==='1 more');
  await landed();
  const {card:old} = last('keys'), answered = count('answer'), opens = count('open');
  tracker.pointer(...middle($('.photo'))); push(1);
  check('after an answer the next question is on the card',who()==='ash' && text('.q')==='Water the ash?' && titles().join()==='Title ash' && text('.name span')==='pond' && !others());
  check('with a number and a clock of its own',card()===old+1 && keys()===2 && pace()==='running' && clock().currentTime<500);
  const way = $('.fan')?.getAnimations()[0]?.effect.getKeyframes()[0], side = Math.sign(middle(icon('ash'))[0]-middle(icon('oak'))[0]);
  check('it comes from the side of its icon, or only fades',(still ? !way?.transform : way?.transform===`translateX(${44*side}px)`) && !$('.photo')?.getAnimations().length);
  check('all of the card is hot, for his pointer may be on it',isHot());
  tracker.press(1,old); tracker.press(1,card()); for (const button of ['.ans button','.hit','.find','.tuck']) $(button)?.click();
  check('and nothing counts in its first second',who()==='ash' && notes()==='Sending: Yes' && count('answer')===answered && count('open')===opens);
  await landed();
  check('Undo of the first hangs under it',hangsUnder() && isShown($('.note .undo')) && isInHot($('.note .undo')) && isAt(surface,goal()));
  push(2);
  check('the second answer sends the first at once, and it folds',!$('.fan') && keys()===0 && count('answer')===answered+1 && last('answer').id==='oak' && notes()==='Sending: Yes|Sending: No');
  await anew(); come(['oak','ash']); come(['fir'],{ask:{question:'Water the fir now, or wait for the evening, when it is cool again and the wind is gone?',answers:['Yes','No']}});
  push(1); await landed();
  const {height:low} = goal(); point($('.note')); push(1); await landed();
  check('a taller card gets its height, also when he points at the note under it',who()==='fir' && goal().height>low+40 && isAt(surface,goal()) && $('.fan').scrollHeight===$('.fan').clientHeight && $$('.ans button').every(isReachable));
  check('and the notes make space for it',hangsUnder());
  await anew(); come(['oak','elm']); push(1);
  check('the next one in the same project',who()==='elm' && text('.q')==='Water the elm?' && text('.name span')==='garden');
  await landed();
  check('is at its place',isAt(surface,goal()) && box($('.photo')).width===310 && document.querySelectorAll('.fan').length===1);
  await anew();
  show([thread('bed',[runs('rose'),runs('lily')])]); show([thread('bed',[asks('rose',{since:1}),asks('lily',{since:2})])]); says('now',['rose','lily']); push(1);
  check('the next one in the same thread',isPopped() && text('.q')==='Water the lily?' && titles().join()==='Title lily' && !others());
  await anew(); come(['oak']); come(['reed']);
  check('one in a project without an icon counts',!icon('reed') && others()==='1 more');
  push(1);
  check('and opens like any other',who()==='reed' && names()==='garden,meadow,pond,yard' && icon('reed').ariaExpanded==='true' && hasDot('reed'));
  const visits = count('open'); icon('ash').click();
  check('an icon that has moved for it takes no click at once',count('open')===visits);
  await landed();
  check('the row has made space for it, and the ring has gone along',isAt(surface,goal()) && $$('.p').every(p => box(p).x>=goal().x) && middle($('.ring')).every((at,axis) => Math.abs(at-middle($('.p[aria-current]'))[axis])<.6));
  await anew(); come(['oak','ash'],{app:'Zed'}); push(1);
  check('"Open in Zed" always folds it',!$('.fan') && last('open').id==='oak' && keys()===0 && !$('.note'));
  end('open'); await landed(); later(61); says('now');
  check('and the other one is a dot',isDot('ash'));

  // Undo.
  await anew(); come(['oak']);
  const began = performance.now(); push(1); await landed();
  check('with nothing left it folds',!$('.fan') && notes()==='Sending: Yes');
  const number = card(), sentSoFar = count('answer');
  point($('.undo')); click('.undo');
  check('Undo brings the card back with a new clock',who()==='oak' && !$('.note') && card()===number+1 && keys()===2 && pace()==='running' && clock().currentTime<500 && count('answer')===sentSoFar);
  await landed();
  check('all of it, though his pointer is where the note was',isAt(surface,goal()) && box($('.photo')).width===310 && box($('.clock')).bottom<goal().bottom);
  await fold(); ahead += began+61000-performance.now(); come(['ash']);
  check('that starts no new minute',who()==='ash');
  await anew(); come(['oak','ash','fir']); push(1); const second = who(); click('.undo');
  check('after going on it brings the first one back, and the second counts again',second==='ash' && who()==='oak' && others()==='2 more' && !$('.note'));
  click('.more');
  check('and is the next one',who()==='ash');
  {
    await anew(); come(['oak','ash']); push(1); const waiting = who(), sentBefore = count('answer');
    says('never'); click('.undo');
    check('switched off with the next question on the card, Undo only cancels',waiting==='ash' && isDot('oak','ash') && !$('.note') && keys()===0 && count('answer')===sentBefore);
    later(61); says('now');
    check('and neither comes when it is on again',isDot('oak','ash'));
  }
  await anew(); set({oak:asks('oak')}); await openCard(icon('oak')); $('.ans button')?.click(); await leave(); click('.undo');
  check('Undo on a card he opened himself only cancels',isDot('oak') && !$('.note'));
  await anew(); come(['oak']); push(1); await landed(); await openCard(icon('ash')); click('.note .undo');
  check('and so it does over a card he has opened since',!isPopped() && titles().join()==='Title ash' && !$('.note') && hasDot('oak'));
  await leave();

  // An answer that can't be sent. The next answer sends it at once.
  await anew(); come(['oak','ash']); push(1); push(1); await landed();
  shortly(() => end('answer',typed));
  check('an answer that fails opens its card, within the minute too',who()==='oak' && text('.error')===typed && text('.q')==='Water the oak?' && keys()===2 && notes()==='Sending: Yes');
  tracker.pointer(...middle($('.photo'))); await wait(300);
  check('the reason stays as long as the card',who()==='oak' && text('.error')===typed);
  tracker.leave(); await fold();
  check('and goes with it',isDot('oak') && !notes().includes(typed));
  await anew(); come(['oak','ash','fir']); push(1); push(1);
  check('two answers, and the third question is on the card',who()==='fir' && last('answer').id==='oak');
  end('answer',typed);
  check('the first one fails and takes its place',who()==='oak' && text('.error')===typed && others()==='1 more');
  await anew(); come(['oak','ash','fir']); push(1); push(1); await landed();
  const {card:held} = last('keys'); tracker.pointer(...middle($('.photo'))); end('answer','Not under his pointer');
  check('but nothing changes on a card he points at',who()==='fir' && card()===held && others()==='1 more' && notes().includes('Not under his pointer'));
  await anew(); come(['oak','ash']); push(1); push(1); await landed(); point($('.undo')); end('answer','Not above that note');
  check('nor does one open above a note he points at',!$('.fan') && notes().includes('Not above that note') && isShown($('.undo')));
  await anew(); come(['oak','ash']); push(1); push(1); tracker.tuck(true); await turned(); end('answer','Not while it is small');
  check('none while it is tucked away',!$('.fan') && notes().includes('Not while it is small'));
  tracker.tuck(false); await turned(); says('now');
  check('nor when he brings it back',!$('.fan') && hasDot('oak'));
  await anew(); set({oak:asks('oak'),elm:asks('elm')}); await openCard(icon('oak'));
  $('.ans button')?.click(); $('.item:nth-child(2) .ans button')?.click(); await leave(); end('answer','Not on his own card');
  check('nor for an answer on a card he opened himself',!$('.fan') && notes().includes('Not on his own card'));

  // The same in a call. Of the rules for a new question only the minute doesn't count here.
  {
    await anew(); come(['oak','ash']); const start = performance.now();
    push(1); push(1); await landed(); says('later');
    shortly(() => end('answer','Typed in a call'));
    check('in a call it opens nothing, and the note says why',isDot('oak') && notes().includes('Typed in a call'));
    come(['fir'],{when:'later'}); await wait(300); later(4); says('now');
    check('nor within 5 s after it',isDot('oak','fir') && !notes().includes('Typed in a call'));
    later(2); says('now');
    check('then it comes before all that waits, with its reason and within the minute',performance.now()-start<30000 && who()==='oak' && text('.error')==='Typed in a call' && others()==='1 more');
    await fold(); ahead += start+61000-performance.now(); come(['elm']);
    check('that starts no new minute either',who()==='elm');
  }
  await anew(); come(['oak','ash']); push(1); push(1); says('later'); later(8); end('answer',typed);
  check('when Swift is late the call still counts',isDot('oak'));
  says('now');
  check('until it says that it is over',who()==='oak' && text('.error')===typed);
  await anew(); come(['oak','ash','fir']); push(1); push(1); says('later'); end('answer',typed);
  check('in a call it takes no place on an open card',who()==='fir' && !others());
  later(6); says('now');
  check('after the call it does',who()==='oak' && text('.error')===typed && others()==='1 more');
  await anew(); come(['oak','ash']); push(1); push(1); says('later'); end('answer',typed); await landed(); await openCard(icon('oak'));
  const hasRead = text('.item[data-thread=oak] .error')===typed;
  await leave(); later(6); says('now');
  check('it does not come once he has read it on a card he opened himself',hasRead && !$('.fan'));
  for (const [what,act,back] of hides) {
    await anew(); come(['oak','ash']); push(1); push(1); says('later'); end('answer','Before it was '+what);
    act(); says(what==='switched off' ? 'never' : 'now'); await turned(); back(); await turned(); later(6); says('now');
    check('it is forgotten once it is '+what,!$('.fan') && hasDot('oak') && notes().includes('Before it was '+what));
  }
  await anew(); come(['oak','ash']); push(1); push(1); says('later'); end('answer',typed);
  tracker.tuck(true); await turned(); tracker.tuck(false); await turned(); later(6); says('now');
  check('tucked and back between passes, a failed answer leaves its dot and reason',isDot('oak') && notes().includes(typed));
  await anew(); come(['oak','ash']); push(1); push(1); says('never'); end('answer','Not while it is off');
  check('none while it is switched off',isDot('oak') && notes().includes('Not while it is off'));
  await anew(); come(['oak','ash']); push(1); push(1); says('now',[],['oak']); end('answer','He sees it there');
  check('nor when he has that session in front of him',isDot('oak') && notes().includes('He sees it there'));
  await anew(); come(['oak','ash']); push(1); push(1); await landed(); point(icon('fir')); end('answer','He is at the row');
  check('nor while he points at the row',!isPopped() && notes().includes('He is at the row'));
  await leave();

  // Two answers fail, one right after the other. Each reason stays with its session.
  await anew(); come(['oak','ash','fir']); push(1); push(1); push(1); await landed();
  {
    const [oak,ash] = onTheirWay(2);
    tracker.hold(false); oak('Oak has words'); await wait(300); ash('Ash has words');
    check('the second one that fails takes the place of the first',who()==='ash' && text('.error')==='Ash has words' && others()==='1 more');
    click('.more');
    check('the first one still says why',who()==='oak' && text('.error')==='Oak has words');
    click('.more');
    check('and so does the second',who()==='ash' && text('.error')==='Ash has words');
    click('.undo'); const taken = who(), hasNone = !text('.error');
    click('.more');
    check('also after an Undo in between',taken==='fir' && hasNone && who()==='oak' && text('.error')==='Oak has words' && others()==='2 more');
    push(1); click('.undo');
    check('until he answers it again',who()==='oak' && !text('.error') && !notes().includes('Oak has words'));
    set({ash:asks('ash',{since:all.ash.since,ask:{question:'Cut the ash?',answers:['Yes','No']}})}); click('.more');
    check('or it asks something else',who()==='ash' && text('.q')==='Cut the ash?' && !text('.error'));
  }
  await anew(); come(['oak','ash','fir']); push(1); push(1); push(1); await landed();
  {
    const [oak,ash] = onTheirWay(2);
    tracker.hold(false); shortly(() => { oak('Oak has words'); ash('Ash has words'); }); await wait(300);
    await fold(); await openCard(icon('oak'));
    check('one that had to leave the card is there when he opens it himself',text('.item[data-thread=oak] .error')==='Oak has words');
    await leave(); await openCard(icon('oak'));
    check('and gone after that',!!$('.item[data-thread=oak]') && !text('.item[data-thread=oak] .error'));
    await leave(); await openCard(icon('ash'));
    check('as is the one the card has folded with',!!$('.item[data-thread=ash]') && !text('.item[data-thread=ash] .error'));
    await leave();
  }

  // "Open" while an answer is on its way.
  await anew(); come(['oak'],{app:'Zed'}); tracker.hold(true);
  const were = count('open'); push(1);
  check('while an answer goes out "Open" folds the card and waits',!$('.fan') && count('open')===were);
  later(61); come(['ash']);
  check('and no card opens meanwhile',isDot('ash'));
  tracker.hold(false); tracker.hold(false);
  check('then it opens, once',count('open')===were+1 && last('open').id==='oak');
  end('open');
  // Swift frees the row after the first answer, and at once the second one has its turn.
  await anew(); come(['oak','ash']); come(['fir'],{app:'Zed'}); push(1); shortly(() => push(1));
  await until(() => last('answer').id==='ash');
  {
    const visited = count('open'), [oak,ash] = onTheirWay(2);
    // Between the two the row is free for a moment.
    tracker.hold(false); push(1);
    check('"Open" folds the card and waits, also in that moment',!$('.fan') && count('open')===visited);
    tracker.hold(false); tracker.hold(true); oak(null);
    check('"Open" waits for the second one too',count('open')===visited);
    tracker.hold(false);
    check('until it has ended',count('open')===visited);
    ash(typed);
    check('then it opens',count('open')===visited+1 && last('open').id==='fir');
    tracker.hold(false);
    check('and only once',count('open')===visited+1);
    check('and the answer that failed opens nothing on his way there',!$('.fan'));
    end('open'); says('now');
    check('but afterwards',who()==='ash' && text('.error')===typed);
  }
  // ---- end
  return `${passed} passed${failed.map(f => ` | FAILED ${f}`).join('')}`;
})()
