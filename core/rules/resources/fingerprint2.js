// ClearPath stub (MPL-2.0, written for ClearPath): stands in for the fingerprintjs2 library when it is blocked. It
// computes nothing about the device; callbacks get an empty result.
(function() {
  'use strict';
  var empty = function(options, callback) {
    var cb = typeof options === 'function' ? options : callback;
    if (typeof cb === 'function') { setTimeout(function() { cb([]); }, 1); }
  };
  var Fingerprint2 = function() {};
  Fingerprint2.get = empty;
  Fingerprint2.getV18 = function(options, callback) { var cb = typeof options === 'function' ? options : callback; if (typeof cb === 'function') { setTimeout(function() { cb('', []); }, 1); } };
  Fingerprint2.getPromise = function() { return Promise.resolve([]); };
  Fingerprint2.x64hash128 = function() { return ''; };
  Fingerprint2.prototype.get = function(callback) { if (typeof callback === 'function') { setTimeout(function() { callback('', []); }, 1); } };
  window.Fingerprint2 = Fingerprint2;
})();
