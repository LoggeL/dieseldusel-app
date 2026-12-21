{{flutter_js}}
{{flutter_build_config}}

// Schriften und CanvasKit kommen vom eigenen Server, nicht von Google.
const config = { canvasKitBaseUrl: "canvaskit/", fontFallbackBaseUrl: "fonts/" };
_flutter.loader.load({
  config,
  onEntrypointLoaded: async (engine) => {
    const app = await engine.initializeEngine(config);
    window.addEventListener("flutter-first-frame", () => {
      document.getElementById("start")?.remove();
    });
    await app.runApp();
  },
});
