'use strict';

(function () {
  var KEY = 'zafe-move';
  var CODE = /^(?:[0-9a-f]{2}){40,1024}$/;

  function remember(code) {
    try { sessionStorage.setItem(KEY, code); } catch (e) { }
  }

  function remembered() {
    try { return sessionStorage.getItem(KEY); } catch (e) { return null; }
  }

  var code = location.hash.slice(1).trim().toLowerCase() || null;
  if (code === null) {
    code = remembered();
  } else if (CODE.test(code)) {
    remember(code);
  }
  if (location.hash) history.replaceState(null, '', location.pathname);

  if (!code || !CODE.test(code)) {
    document.getElementById('missing').hidden = false;
    return;
  }

  var open = document.getElementById('open');
  open.href = open.getAttribute('data-scheme') + '://move-server#' + code;

  var status = document.getElementById('copied');
  document.getElementById('copy').addEventListener('click', function () {
    function done() { status.textContent = 'Copied.'; }
    function failed() { status.textContent = 'Couldn\'t copy. Copy the link from the message instead.'; }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(location.origin + '/move-server#' + code).then(done, failed);
    } else {
      failed();
    }
  });

  document.getElementById('move').hidden = false;
})();
