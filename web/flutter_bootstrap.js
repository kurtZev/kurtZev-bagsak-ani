{{flutter_js}}
{{flutter_build_config}}

// BagsakAni's own startup, replacing Flutter's default flutter_bootstrap.js.
// It differs from the default in two ways only:
//
// 1. No serviceWorkerSettings. Flutter's own flutter_service_worker.js is
//    deprecated: in this Flutter version it unregisters every service worker
//    and reloads the page, which would remove BagsakAni's offline worker
//    (bagsakani_sw.js, registered from index.html).
// 2. CanvasKit, the rendering engine, is loaded from this site (canvaskit/ in
//    build/web) instead of www.gstatic.com. Same renderer and same files,
//    but always the exact build that matches main.dart.js, and on the same
//    origin so the offline worker can keep a copy.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
  },
});
