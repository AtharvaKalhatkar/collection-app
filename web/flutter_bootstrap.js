{{flutter_js}}
{{flutter_build_config}}

// index.html registers the app's sw.js; do not register a competing worker.
(function () {
  var retry = new URL(window.location.href).searchParams.get('app-retry');
  if (retry) {
    _flutter.buildConfig.builds.forEach(function (build) {
      if (build.mainJsPath) build.mainJsPath += '?app-retry=' + encodeURIComponent(retry);
    });
  }
  function status(message, failed) {
    if (window.setAppBootStatus) window.setAppBootStatus(message, failed);
  }
  function fail(error) {
    console.error('App startup failed:', error);
    status('App could not finish opening. Tap Retry opening app.', true);
  }
  _flutter.loader.load({
    onEntrypointLoaded: async function (engineInitializer) {
      try {
        status('Preparing display engine…');
        var runner = await engineInitializer.initializeEngine();
        status('Opening your dashboard…');
        await runner.runApp();
      } catch (error) { fail(error); }
    }
  }).catch(fail);
})();
