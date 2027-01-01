// The one surface: how big it is, where it hangs, how it moves, and the tiles on it.
window.shape = (() => {
  const surface = document.querySelector('.shape');
  let width = 0, height = 0, outset = 0;
  // Of the icons and tools. What unfolds hangs from them.
  const rowHeight = 58;
  // The corner of the page it hangs from, and how far from there. It unfolds away from it, so the row stays where it is.
  const usual = {corner:'tr',x:14,y:6}, margin = 6;
  // At the page's end its shadow would be cut off, so it stays further away from there.
  const bottom = 30;
  let place = usual, isPlaced = false, x, y, left, up, reach = 0;

  function still() { return matchMedia('(prefers-reduced-motion:reduce)').matches; }

  // `jump` is for news from outside: only what he does himself may move something. 'width' lets the height glide.
  // Tells whether the size is a new one.
  function resize(newWidth, newHeight, jump, extra, label) {
    // Keep the icons fixed. Near an edge the panel grows inward, and the tools always need 80px.
    let spread = x <= rowHeight ? 0 : Math.max(0,Math.min(x-14,extra/2,extra-80));
    const opposite = label && spread >= 100;
    if (label && !opposite) spread = Math.min(spread,Math.max(0,extra-80-label-24));
    surface.classList.toggle('opposite',!!opposite);
    surface.style.setProperty('--label',Math.max(0,spread-24)+'px');
    if (outset === spread && width === newWidth && height === newHeight) return false;
    outset = spread;
    surface.style.setProperty('--goal',outset+'px');
    surface.style.setProperty('--glide',jump ? '0s' : '');
    surface.style.setProperty('--side',outset ? '50%' : '');
    width = newWidth;
    height = newHeight;
    surface.style.transitionProperty = jump === 'width' ? 'height' : jump ? 'none' : '';
    surface.style.width = width+'px';
    surface.style.height = height+'px';
    return true;
  }

  // Swift says it with every state. From the second time on it may be older than what he has done since.
  function start(from) {
    if (isPlaced) return false;
    isPlaced = true;
    place = from ?? usual;
    return true;
  }

  // `widest` is what the row may unfold to. On a page too small for his place it hangs closer to the corner, and `place` stays.
  function hang(widest = reach) {
    reach = widest;
    const [side,end] = [...place.corner].reverse(), within = (n, ...most) => Math.floor(Math.max(Math.min(n,14),Math.min(n,...most)));
    left = side === 'l';
    up = end === 'b';
    x = within(Math.max(margin,place.x),(innerWidth-56)/2,innerWidth-14-widest);
    y = within(Math.max(up ? bottom : margin,place.y),(innerHeight-rowHeight)/2);
    surface.classList.toggle('left',left);
    surface.classList.toggle('up',up);
    surface.style.setProperty('--x',x+'px');
    surface.style.setProperty('--y',y+'px');
  }

  // Where the surface ends up. Its own rect lies while it moves. A pull counts only when he lets go.
  function goal() { return new DOMRect(left ? x-outset : innerWidth-x-width+outset,up ? innerHeight-y-height : y,width,height); }

  // Of that, the part with the icons. With `span` only so much of it, from where the icons begin.
  function row(span) {
    const r = goal(), high = Math.min(height,rowHeight), inset = span ? outset : 0, w = span ?? width;
    return new DOMRect(left ? r.x+inset : r.right-w-inset,up ? r.bottom-high : r.y,w,high);
  }

  // What is left of the page for what unfolds.
  function free() { return {width:innerWidth-14-x,height:innerHeight-14-y-rowHeight}; }

  // Something that lies `from` px away from the row's outer edge.
  function beside(from, w, h) {
    const r = goal();
    return new DOMRect(left ? r.x : r.right-w,up ? r.bottom-from-h : r.y+from,w,h);
  }

  // What the panel has to show of the page: the surface with its shadow, and `more` px where the tools come out.
  function room(more) {
    const r = goal(), x = Math.max(0,r.x-44-(left ? 0 : more)), y = Math.max(0,r.y-44);
    return {x,y,width:Math.min(innerWidth,r.right+44+(left ? more : 0))-x,height:Math.min(innerHeight,r.bottom+44)-y};
  }

  // Where he pressed on the row or on the collapsed icon, and how far he has pulled it since.
  let press, pulled, wasPulled = false, began, ended;
  function onPull(first, last) { began = first; ended = last; }

  addEventListener('mousedown', event => {
    drop();
    wasPulled = false;
    const isRow = event.target.closest('.shape') && !event.target.closest('.fan,.finder,.titled .name');
    press = isRow && !event.button && !event.ctrlKey ? {x:event.clientX,y:event.clientY} : null;
  });

  // The click at the end of a pull is none.
  addEventListener('click', event => {
    if (!wasPulled || !event.detail) return;
    wasPulled = false;
    event.stopImmediatePropagation();
  }, true);

  // It is where it belongs, but seems to come there from `x`, `y` px beside it. By `translate`, since `transform` follows his hand.
  let gliding;
  function glide(x, y) {
    if (still() || Math.hypot(x,y) < 1) return;
    gliding = surface.animate([{translate:x+'px '+y+'px'},{translate:'0 0'}],{duration:240,easing:'cubic-bezier(.2,1.04,.3,1)'});
  }

  // Ends a glide and tells how far it still had to go.
  function halt() {
    const [x = 0, y = 0] = getComputedStyle(surface).translate.split(' ').map(n => parseFloat(n) || 0);
    gliding?.cancel();
    return [x,y];
  }

  // These two come from Swift, since outside its panel the page hears nothing.
  function drag(toX, toY) {
    if (!press || !pulled && Math.hypot(toX-press.x,toY-press.y) <= 6) return;
    if (!pulled) {
      const [restX,restY] = halt();
      pulled = {};
      wasPulled = true;
      // Its own layer, or every step would paint it again.
      surface.style.willChange = 'transform';
      began();
      // What he holds may have gone in. Then the row comes under his hand. The badge of the collapsed icon sticks out by 6 px.
      const r = row(), end = r.right+(surface.matches('.tucked') ? 6 : 0), seen = press.x-restX;
      const x = seen < r.left ? r.left+20 : seen > end ? r.right-20 : seen;
      press = {x,y:press.y-restY};
      glide(x-seen,0);
    }
    const r = goal(), within = (by, near, far, end) => Math.max(margin-near,Math.min(end-far,by));
    pulled = {to:{x:toX,y:toY},x:within(toX-press.x,r.x,r.right,innerWidth-margin),y:within(toY-press.y,r.y,r.bottom,innerHeight-bottom)};
    surface.style.transform = 'translate('+pulled.x+'px,'+pulled.y+'px)';
  }

  function drop() {
    press = null;
    if (!pulled) return;
    const r = goal(), at = {l:r.x+pulled.x,t:r.y+pulled.y}, {to} = pulled, [restX,restY] = halt();
    at.r = innerWidth-width-at.l;
    at.b = innerHeight-height-at.t;
    const y = at.b < at.t ? 'b' : 't', x = at.l < at.r ? 'l' : 'r';
    // News can have made it wider than there was room for since the last step.
    place = {corner:y+x,x:Math.max(margin,Math.round(at[x])),y:Math.max(y === 'b' ? bottom : margin,Math.round(at[y]))};
    if (place.corner === usual.corner && Math.hypot(place.x-usual.x,place.y-usual.y) <= 24) place = usual;
    pulled = null;
    surface.style.transform = surface.style.willChange = '';
    hang();
    const now = goal();
    glide(at.l-now.x+restX,at.t-now.y+restY);
    ended(place === usual ? {} : place,to);
  }

  // Calls back once, at the end of the motion that runs, or at once when nothing moves.
  function whenDone(callback, nodes = [surface]) {
    // What has just faded out keeps its last frame, and waiting for that would never end.
    const motions = nodes.flatMap(node => node?.getAnimations() ?? []).filter(motion => motion.playState !== 'finished');
    if (!motions.length) return callback();
    // A new size in mid-motion ends the old motion and starts another.
    Promise.allSettled(motions.map(m => m.finished)).then(() => whenDone(callback,nodes));
  }

  // With Reduce Motion everything only fades. What leaves starts from how it looks now, also in the middle of its entry.
  function play(node, frames, duration, easing, fill = 'none') {
    const fade = fill === 'none' ? [{opacity:0},{opacity:1}] : [{opacity:0}];
    return node.animate(still() ? fade : frames,{duration:still() ? 100 : duration,easing,fill});
  }

  function vanish(node, frames, duration, easing) {
    play(node,frames,duration,easing,'forwards').onfinish = () => node.remove();
  }

  let paints = [];
  // The colour runs out of the icon whose middle is at `x`, over the colour before it. The surface already has its new size,
  // but it is still on its way there, so this counts from the side that stays. `isSlow` is for a card that opens by itself.
  function pour(colour, x, isSlow) {
    const paint = document.createElement('div'), under = paints;
    paint.className = 'paint';
    paint.style.setProperty('--c',colour);
    surface.querySelector('.problem').before(paint);
    paints = [...under,paint];
    const r = goal(), end = (far, n) => far ? 'calc(100% - '+n+'px)' : n+'px';
    const across = (left ? x-r.x : r.right-x)-outset;
    const origin = 'calc('+end(!left,across)+(left ? ' + ' : ' - ')+'var(--outset))';
    const place = 'px at '+origin+' '+end(up,rowHeight/2)+')';
    play(paint,[{clipPath:'circle(14'+place},{clipPath:'circle('+Math.hypot(width,height)+place}],isSlow ? 520 : 240,isSlow ? 'cubic-bezier(.3,.1,.2,1)' : 'cubic-bezier(.25,.6,.4,1)').onfinish = () => {
      for (const old of under) old.remove();
      paints = paints.filter(p => !under.includes(p));
    };
  }

  function dry() {
    for (const paint of paints) vanish(paint,[{opacity:0}],190,'ease-in');
    paints = [];
  }

  // A card that opens by itself: the photo grows out of its icon, and then `words` follow one after the other.
  function grow(fan, photo, icon, words) {
    const to = photo.getBoundingClientRect(), from = icon.getBoundingClientRect(), easing = 'cubic-bezier(.2,1.12,.3,1)';
    const x = from.x+from.width/2-to.x-to.width/2, y = from.y+from.height/2-to.y-to.height/2;
    // The icon is outside of what scrolls, and the photo would be cut off there.
    fan.style.overflow = 'visible';
    photo.animate([{transform:'translate('+x+'px,'+y+'px) scale('+icon.offsetWidth/to.width+','+icon.offsetHeight/to.height+')',opacity:.2},{opacity:1,offset:.35},{transform:'none',opacity:1}],
      {duration:520,easing}).onfinish = () => { fan.style.overflow = ''; };
    words.forEach((node,i) => node.animate([{transform:'translateY('+(up ? -16 : 16)+'px)',opacity:0,offset:0}],{duration:380,delay:150+50*i,easing,fill:'backwards'}));
  }

  // Around the icons nothing comes from the side, or it would look as if it still had to find the middle.
  function slide(direction, along, across) {
    return direction && !outset ? 'translateX('+along*direction+'px)' : 'translateY('+(up ? across : -across)+'px)';
  }

  // `direction` is where he goes along the row: 1 is to the right, -1 to the left, 0 not at all.
  function enter(node, direction) {
    const from = slide(direction,44,26)+(direction ? '' : ' scale(.97)');
    play(node,[{transform:from,opacity:0},{opacity:1,offset:.55},{transform:'none',opacity:1}],230,'cubic-bezier(.2,.9,.25,1)');
  }

  function leave(node, direction) {
    if (node.contains(document.activeElement)) document.activeElement.blur();
    node.inert = true;
    const to = slide(direction,-34,14);
    vanish(node,[{transform:to,opacity:0}],direction ? 130 : 150,'ease-out');
  }

  // The photo itself goes home into its icon, since a copy would have to load the picture again. An empty one keeps its place.
  function fly(photo, icon) {
    const from = photo.getBoundingClientRect(), to = icon.getBoundingClientRect(), stay = photo.cloneNode(), look = getComputedStyle(photo);
    const seen = photo.closest('.fan').getBoundingClientRect(), cut = [seen.top-from.top,from.bottom-seen.bottom].map(n => Math.max(0,n)+'px');
    for (const name of ['--c','--k','--title']) photo.style.setProperty(name,look.getPropertyValue(name));
    for (const side of ['left','top','width','height']) photo.style[side] = from[side]+'px';
    stay.style.visibility = 'hidden';
    photo.replaceWith(stay);
    photo.classList.add('flying');
    document.body.append(photo);
    const x = to.x+to.width/2-from.x-from.width/2, y = to.y+to.height/2-from.y-from.height/2;
    photo.animate([{transform:'none',opacity:1},{opacity:1,offset:.7},{transform:'translate('+x+'px,'+y+'px) scale(.12)',opacity:.1}],
      {duration:330,easing:'cubic-bezier(.45,0,.2,1)',fill:'forwards'}).finished.then(() => { photo.remove(); land(icon); },() => photo.remove());
    // Where he had scrolled it out of sight it comes in sight only on the way.
    if (cut.join() !== '0px,0px') photo.animate([{clipPath:'inset('+cut.join(' 0 ')+')'},{clipPath:'inset(0)'}],330);
  }

  function land(icon, scale = 1.17, duration = 300) {
    if (!still()) icon.animate([{scale:1},{scale},{scale:1}],{duration,easing:'ease-out'});
  }

  // One of its sessions starts to need him.
  function nod(icon) {
    if (still()) return;
    const bloom = document.createElement('span');
    bloom.className = 'bloom';
    icon.append(bloom);
    icon.animate([{rotate:'0deg'},{rotate:'-9deg'},{rotate:'7deg'},{rotate:'-3deg'},{rotate:'0deg'}],{duration:520,easing:'ease-in-out'});
    bloom.animate([{scale:.9,opacity:1},{scale:1.75,opacity:0}],{duration:900,easing:'cubic-bezier(.1,.7,.3,1)',fill:'forwards'}).onfinish = () => bloom.remove();
  }

  function draw(tag, attributes) {
    const node = document.createElementNS('http://www.w3.org/2000/svg',tag);
    for (const [name,value] of Object.entries(attributes)) node.setAttribute(name,value);
    return node;
  }

  function tile(project, glyph = true) {
    const node = draw('svg',{class:'tile',viewBox:'0 0 40 40','aria-hidden':'true'});
    node.append(draw('use',{href:'#outline',fill:project.tile}));
    if (glyph) {
      const letter = draw('text',{x:20,y:26.7,fill:project.ink});
      letter.textContent = project.letter;
      const icon = draw('image',{width:40,height:40,'clip-path':'url(#cut)'});
      icon.onerror = () => icon.replaceWith(letter);
      if (project.icon) icon.setAttribute('href',project.icon);
      node.append(project.icon ? icon : letter);
    }
    node.append(draw('use',{href:'#gloss'}));
    return node;
  }

  hang();
  return {rowHeight, get outset() { return outset; }, get left() { return left; }, get up() { return up; }, get isPulled() { return !!pulled; },
    still, resize, start, hang, goal, row, free, beside, room, onPull, drag, drop, whenDone, draw, tile, pour, dry, enter, grow, leave, fly, land, nod};
})();
