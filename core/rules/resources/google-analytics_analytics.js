// ClearPath stub (MPL-2.0, written for ClearPath): stands in for Google Analytics' analytics.js when the real one is
// blocked. It sends nothing. It keeps pages working that wait for Analytics to answer: every "hitCallback" given to
// ga() is called, and the commands the page queued before are answered the same way.
(function() {
  'use strict';
  var noop = function() {};
  var callHitCallback = function(args) {
    for (var i = 0; i < args.length; i++) {
      var a = args[i];
      if (a && typeof a === 'object' && typeof a.hitCallback === 'function') {
        try { a.hitCallback(); } catch (e) {}
      }
    }
  };
  var tracker = { get: noop, set: noop, send: function() { callHitCallback(arguments); } };
  var ga = function() {
    var args = Array.prototype.slice.call(arguments);
    if (typeof args[0] === 'function') { try { args[0](tracker); } catch (e) {} return; }
    callHitCallback(args);
  };
  ga.create = function() { return tracker; };
  ga.getByName = function() { return tracker; };
  ga.getAll = function() { return [tracker]; };
  ga.remove = noop;
  ga.loaded = true;
  var name = window.GoogleAnalyticsObject || 'ga';
  var queued = window[name] && window[name].q;
  window[name] = ga;
  if (Array.isArray(queued)) { for (var i = 0; i < queued.length; i++) { ga.apply(null, queued[i]); } }
})();
