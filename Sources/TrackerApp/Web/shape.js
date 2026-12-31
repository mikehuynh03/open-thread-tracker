// The one surface: how big it is, where it hangs, how it moves, and the tiles on it.
window.shape = (() => {
  const surface = document.querySelector('.shape');
  const icons = surface.querySelector('.icons');
  let width = 0, height = 0;
  // Of the icons and tools. What unfolds hangs from them.
  const rowHeight = 58;
  // The corner of the page it hangs from, and how far from there. It unfolds away from it, so the row stays where it is.
  const usual = {corner:'tr',x:14,y:6}, margin = 6;
  // At the page's end its shadow would be cut off, so it stays further away from there.
  const bottom = 30;
  let place = usual, isPlaced = false, x, y, left, up, reach = 0, length = 0, vertical = false;
  let landing;
  const easing = 'cubic-bezier(.2,1.04,.3,1)';

  function still() { return matchMedia('(prefers-reduced-motion:reduce)').matches; }

  // `jump` is for news from outside: only what he does himself may move something. 'width' lets the height glide.
  // Tells whether the size is a new one.
  function resize(newWidth, newHeight, jump) {
    if (width === newWidth && height === newHeight && !landing) return false;
    width = newWidth;
    height = newHeight;
    surface.style.transitionProperty = jump === 'width' ? 'height' : jump ? 'none' : '';
    surface.style.width = width+'px';
    surface.style.height = height+'px';
    if (landing) settle();
    return true;
  }

  // Swift says it with every state. From the second time on it may be older than what he has done since.
  function start(from) {
    if (isPlaced) return false;
    isPlaced = true;
    place = from ?? usual;
    hang();
    return true;
  }

  // `widest` is what the row may unfold to. On a page too small for his place it hangs closer to the corner, and `place` stays.
  function hang(widest = reach, span = length) {
    length = span;
    reach = widest;
    const [side,end] = [...place.corner].reverse(), within = (n, ...most) => Math.floor(Math.max(Math.min(n,14),Math.min(n,...most)));
    left = side === 'l';
    up = end === 'b';
    vertical = place.edge === 'l' || place.edge === 'r';
    // A docked position records the centre of the icons. Reserve space for tools so hover never displaces them.
    const along = (distance, limit) => Math.max(0,Math.min(Math.round(distance-span/2),limit));
    if (place.edge) {
      x = vertical ? 0 : along(place.x,innerWidth-widest);
      y = vertical ? along(place.y,innerHeight-widest) : 0;
    } else {
      x = within(Math.max(margin,place.x),(innerWidth-56)/2,innerWidth-14-widest);
      y = within(Math.max(up ? bottom : margin,place.y),(innerHeight-rowHeight)/2);
    }
    surface.classList.toggle('docked',!!place.edge);
    surface.classList.toggle('vertical',vertical);
    surface.classList.toggle('corner',!!place.edge && !x && !y);
    surface.classList.toggle('left',left);
    surface.classList.toggle('up',up);
    surface.style.setProperty('--x',x+'px');
    surface.style.setProperty('--y',y+'px');
  }

  // Where the surface ends up. Its own rect lies while it moves. A pull counts only when he lets go.
  function goal() { return new DOMRect(left ? x : innerWidth-x-width,up ? innerHeight-y-height : y,width,height); }

  // Of that, the part with the icons.
  function row() {
    const r = goal(), high = Math.min(height,rowHeight);
    if (vertical) {
      const w = Math.min(width,rowHeight), h = Math.min(height,length+(surface.matches('.open') ? 80 : 0));
      return new DOMRect(left ? r.x : r.right-w,up ? r.bottom-h : r.y,w,h);
    }
    return new DOMRect(r.x,up ? r.bottom-high : r.y,width,high);
  }

  // What is left of the page for what unfolds.
  function free() { return {width:innerWidth-14-x-(vertical ? rowHeight : 0),height:innerHeight-14-y-(vertical ? 0 : rowHeight)}; }

  // Something that lies `from` px away from the row's outer edge.
  function beside(from, w, h) {
    const r = goal();
    return new DOMRect(left ? r.x : r.right-w,up ? r.bottom-from-h : r.y+from,w,h);
  }

  function content(line,w,h) {
    const r = beside((vertical ? 0 : rowHeight)+(up ? 0 : line),w,h);
    if (vertical) r.x += left ? rowHeight : -rowHeight;
    return r;
  }

  // What the panel has to show of the page: the surface with its shadow, and `more` px where the tools come out.
  function room(more) {
    const r = goal(), dx = vertical ? 0 : more, dy = vertical ? more : 0;
    const x = Math.max(0,r.x-44-(left ? 0 : dx)), y = Math.max(0,r.y-44-(up ? dy : 0));
    return {x,y,width:Math.min(innerWidth,r.right+44+(left ? dx : 0))-x,height:Math.min(innerHeight,r.bottom+44+(up ? 0 : dy))-y};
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
    gliding = surface.animate([{translate:x+'px '+y+'px'},{translate:'0 0'}],{duration:240,easing});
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
      pulled = {edge:place.edge};
      wasPulled = true;
      // Its own layer, or every step would paint it again.
      surface.style.willChange = 'transform';
      began();
      // What he holds may have gone in. Then the row comes under his hand. The badge of the collapsed icon sticks out by 6 px.
      const r = row(), extra = surface.matches('.tucked') ? 6 : 0;
      const grip = (at,near,far) => at < near-extra ? near+20 : at > far+extra ? far-20 : at;
      const px = press.x-restX, py = press.y-restY;
      press = {x:grip(px,r.left,r.right),y:grip(py,r.top,r.bottom)};
      glide(press.x-px,press.y-py);
    }
    const r = goal(), dx = toX-press.x, dy = toY-press.y;
    const gaps = {l:r.left+dx,r:innerWidth-r.right-dx,t:r.top+dy,b:innerHeight-r.bottom-dy};
    // A tall column can touch the top or bottom while the pointer is still in the middle.
    if (vertical) {
      gaps.t = Math.max(gaps.t,toY-rowHeight/2);
      gaps.b = Math.max(gaps.b,innerHeight-toY-rowHeight/2);
    }
    // Keep the first edge through a corner. Pulling clear takes more travel than snapping in.
    let edge = pulled.edge;
    if (!edge || gaps[edge] > 20) {
      const side = gaps.l < gaps.r ? 'l' : 'r', end = gaps.t < gaps.b ? 't' : 'b';
      if (gaps[side] >= margin) edge = gaps[end] < margin ? end : undefined;
      else if (gaps[end] >= margin) edge = side;
      else {
        // One drag event crossed both edges. Which threshold did it pass first?
        const last = pulled.to ?? press;
        edge = (margin-gaps[side])*Math.abs(toY-last.y) > (margin-gaps[end])*Math.abs(toX-last.x) ? side : end;
      }
    }
    const within = (by, near, far, end) => Math.max(-near,Math.min(end-far,by));
    pulled = {edge,to:{x:toX,y:toY},x:within(dx,r.x,r.right,innerWidth),y:within(dy,r.y,r.bottom,innerHeight)};
    surface.style.transform = 'translate('+pulled.x+'px,'+pulled.y+'px)';
  }

  function drop() {
    const grip = press;
    press = null;
    if (!pulled) return;
    const r = goal(), at = {l:r.x+pulled.x,t:r.y+pulled.y}, {to} = pulled, [restX,restY] = halt();
    at.r = innerWidth-width-at.l;
    at.b = innerHeight-height-at.t;
    const {edge} = pulled, side = edge === 'l' || edge === 'r';
    const tucked = surface.matches('.tucked');
    const scrolled = vertical && !tucked && surface.matches('.scrolling');
    const span = scrolled ? icons.scrollHeight : vertical ? height : width;
    const held = vertical ? grip.y-r.y+(scrolled ? icons.scrollTop : 0) : grip.x-r.x;
    if (edge || place.edge) {
      const before = surface.getBoundingClientRect();
      const tiles = !still() && !tucked && vertical !== side
        ? [...surface.querySelectorAll('.p,.ring')].map(node => [node,node.getBoundingClientRect()]) : [];
      landing = {before,tiles,scroll:side && !vertical && !tucked ? held-to.y : null};
    }
    if (edge) {
      const horizontal = edge === 't' || edge === 'b';
      // A turn around the grabbed tile keeps it under the pointer, even on a long row.
      const centre = !tucked && vertical !== side ? (horizontal ? to.x : to.y)+span/2-held
        : horizontal ? at.l+width/2 : at.t+height/2;
      const end = horizontal ? innerWidth : innerHeight;
      const near = centre <= end/2;
      const corner = horizontal ? edge+(near ? 'l' : 'r') : (near ? 't' : 'b')+edge;
      const along = Math.min(centre,end-centre);
      const distance = along <= span/2+12 ? 0 : Math.round(along);
      place = {corner,edge,x:horizontal ? distance : 0,y:horizontal ? 0 : distance};
    } else {
      // When a column becomes a row, keep the project he grabbed under his hand.
      if (vertical) {
        const w = tucked ? 56 : span, h = tucked ? 56 : width;
        at.l = to.x-(tucked ? w/2 : held);
        at.t = to.y-h/2;
        at.r = innerWidth-w-at.l;
        at.b = innerHeight-h-at.t;
      }
      const y = at.b < at.t ? 'b' : 't', x = at.l < at.r ? 'l' : 'r';
      place = {corner:y+x,x:Math.max(margin,Math.round(at[x])),y:Math.max(y === 'b' ? bottom : margin,Math.round(at[y]))};
      if (place.corner === usual.corner && Math.hypot(place.x-usual.x,place.y-usual.y) <= 24) place = usual;
    }
    pulled = null;
    surface.style.transform = surface.style.willChange = '';
    hang();
    if (!landing) {
      const now = goal();
      glide(at.l-now.x+restX,at.t-now.y+restY);
    }
    ended(place === usual ? {} : place,to);
  }

  // The size eases in CSS. Offset the new anchor and each upright tile from their last visible positions.
  function settle() {
    const {before,tiles,scroll} = landing;
    landing = null;
    if (scroll !== null && surface.matches('.scrolling')) icons.scrollTop = scroll+row().top;
    if (still()) return;
    const after = surface.getBoundingClientRect();
    const dx = before.x-after.x, dy = before.y-after.y;
    for (const [node,old] of tiles) {
      const r = node.getBoundingClientRect();
      node.animate([{translate:(old.x-r.x-dx)+'px '+(old.y-r.y-dy)+'px',scale:1},{scale:.86,offset:.5},{translate:'0 0',scale:1}],{duration:240,easing});
    }
    glide(dx,dy);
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
  // The colour runs out of the icon whose middle is at `centre`, over the colour before it. The surface already has its new size,
  // but it is still on its way there, so this counts from the side that stays.
  function pour(colour, centre) {
    const paint = document.createElement('div'), under = paints;
    paint.className = 'paint';
    paint.style.setProperty('--c',colour);
    surface.querySelector('.problem').before(paint);
    paints = [...under,paint];
    const r = goal(), end = (far, n) => far ? 'calc(100% - '+n+'px)' : n+'px';
    const across = vertical ? rowHeight/2 : left ? centre-r.x : r.right-centre;
    const down = !vertical ? rowHeight/2 : up ? r.bottom-centre : centre-r.y;
    const place = 'px at '+end(!left,across)+' '+end(up,down)+')';
    play(paint,[{clipPath:'circle(14'+place},{clipPath:'circle('+Math.hypot(width,height)+place}],240,'cubic-bezier(.25,.6,.4,1)').onfinish = () => {
      for (const old of under) old.remove();
      paints = paints.filter(p => !under.includes(p));
    };
  }

  function dry() {
    for (const paint of paints) vanish(paint,[{opacity:0}],190,'ease-in');
    paints = [];
  }

  // `direction` is where he goes along the row: 1 is to the right, -1 to the left, 0 not at all.
  function enter(node, direction) {
    const from = slide(direction,44,26)+(direction ? '' : ' scale(.97)');
    play(node,[{transform:from,opacity:0},{opacity:1,offset:.55},{transform:'none',opacity:1}],230,'cubic-bezier(.2,.9,.25,1)');
  }

  function slide(direction, along, across) {
    if (direction) return (vertical ? 'translateY(' : 'translateX(')+along*direction+'px)';
    return vertical ? 'translateX('+(left ? -across : across)+'px)' : 'translateY('+(up ? across : -across)+'px)';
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
    for (const name of ['--c','--k']) photo.style.setProperty(name,look.getPropertyValue(name));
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
  return {rowHeight, content, get vertical() { return vertical; }, get docked() { return !!place.edge; }, get left() { return left; }, get up() { return up; }, get isPulled() { return !!pulled; },
    still, resize, start, hang, glide, goal, row, free, beside, room, onPull, drag, drop, whenDone, draw, tile, pour, dry, enter, leave, fly, land, nod};
})();
