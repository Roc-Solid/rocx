// The updater plugin's script (packages/device): every page loads it before start.js. A phone's app
// takes updates over the air (D-268); a page in a browser is as new as its load, so there is nothing
// to say or do here: `Updates.ready!()` stays false, never asking again, `Updates.version!()` "", and its
// two calls do nothing.
window.rocxAsks = { ...window.rocxAsks, "updates.state": () => "none", "updates.version": () => "" };
window.rocxEffects = { ...window.rocxEffects, "updates.restart": () => {}, "updates.check": () => {} };
