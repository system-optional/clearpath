// ClearPath stub (MPL-2.0, written for ClearPath): stands in for Google Tag Manager / gtag.js when the real one is
// blocked. It sends nothing. Pages that wait for an "eventCallback" pushed to dataLayer (or given to gtag) get it.
(function() {
  'use strict';
  var callEventCallback = function(item) {
    if (item && typeof item === 'object' && typeof item.eventCallback === 'function') {
      try { item.eventCallback(); } catch (e) {}
    }
  };
  var name = 'dataLayer';
  var dl = window[name] = window[name] || [];
  for (var i = 0; i < dl.length; i++) { callEventCallback(dl[i]); if (dl[i] && dl[i].length) { for (var j = 0; j < dl[i].length; j++) callEventCallback(dl[i][j]); } }
  var push = dl.push;
  dl.push = function() {
    for (var k = 0; k < arguments.length; k++) {
      callEventCallback(arguments[k]);
      if (arguments[k] && arguments[k].length) { for (var m = 0; m < arguments[k].length; m++) callEventCallback(arguments[k][m]); }
    }
    return push.apply(dl, arguments);
  };
  window.google_tag_manager = window.google_tag_manager || {};
})();
