{{flutter_js}}
{{flutter_build_config}}

// Version query string busts Cloudflare's 4-hour Browser Cache TTL so every
// release loads immediately without requiring a hard refresh.
const _bagsakaniBuildV = '202612111625';
if (window._flutter && _flutter.buildConfig && Array.isArray(_flutter.buildConfig.builds)) {
  for (const b of _flutter.buildConfig.builds) {
    if (b && b.mainJsPath && !b.mainJsPath.includes('?')) {
      b.mainJsPath = b.mainJsPath + '?v=' + _bagsakaniBuildV;
    }
  }
}
_flutter.loader.load();
