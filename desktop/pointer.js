// Tells the page about the pointer, as the Mac app does from outside. It runs in the page.
(() => {
  const {tracker} = window, surface = document.querySelector('.shape');
  let isPressed = false;
  const press = on => {
    isPressed = on;
    webkit.messageHandlers.tracker.postMessage({type:'press', on});
  };
  const release = () => {
    // Then the page has said where the row is now.
    isPressed = false;
    tracker.drop();
    press(false);
  };
  // Tucked away it is silent about the pointer.
  const isSilent = () => surface.matches('.tucked');

  addEventListener('mousedown', event => { if (!event.button) press(true); }, true);
  addEventListener('mouseup', event => { if (!event.button && isPressed) release(); }, true);
  addEventListener('mousemove', event => {
    // The button can come up where the page doesn't hear of it, as over the right-click menu.
    if (isPressed && !(event.buttons & 1)) release();
    if (isPressed) {
      tracker.drag(event.clientX, event.clientY);
      webkit.messageHandlers.tracker.postMessage({type:'pulled', rect:surface.getBoundingClientRect().toJSON()});
    } else if (!isSilent()) tracker.pointer(event.clientX, event.clientY);
  });
  document.documentElement.addEventListener('mouseleave', () => { if (!isPressed && !isSilent()) tracker.leave(); });
})();
