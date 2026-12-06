// This script is included only in published direct-tool documents. If it
// cannot load, the static document remains usable without JavaScript.
(() => {
  const root = document.documentElement;
  root.classList.add('upeg-tool-loading');
  let settled = false;
  let message;
  const loadingTimer = setTimeout(() => {
    if (settled) return;
    message = document.createElement('p');
    message.id = 'upeg-tool-loading-message';
    message.setAttribute('role', 'status');
    message.textContent = (navigator.language || '').toLowerCase().startsWith('ko')
      ? '도구를 여는 중입니다…' : 'Opening tool…';
    document.body.appendChild(message);
  }, 1000);
  // A missing signal must never leave the app or static links masked forever.
  const failureTimer = setTimeout(fail, 30000);
  function settle() {
    if (settled) return false;
    settled = true;
    clearTimeout(loadingTimer);
    clearTimeout(failureTimer);
    message?.remove();
    root.classList.remove('upeg-tool-loading');
    return true;
  }
  function fail() {
    if (!settle()) return;
    root.classList.add('upeg-tool-failed');
    const introduction = document.getElementById('app-introduction');
    if (introduction) introduction.hidden = false;
  }
  window.addEventListener('upeg-tool-ready', () => {
    // Flutter's post-frame callback precedes browser presentation. Keep the
    // cover through the next paint so the previous board frame cannot flash.
    requestAnimationFrame(() => requestAnimationFrame(() => {
      settle();
      root.classList.remove('upeg-tool-failed');
      const introduction = document.getElementById('app-introduction');
      if (introduction) introduction.hidden = true;
    }));
  }, { once: true });
  window.addEventListener('upeg-tool-error', fail, { once: true });
  window.addEventListener('error', (event) => {
    // Resource errors do not bubble. Ignore unrelated optional resources.
    if (event.target === window || /(?:flutter_bootstrap|main\.dart)\.js(?:\?|$)/.test(event.target?.src || '')) fail();
  }, true);
  window.addEventListener('unhandledrejection', fail);
})();
