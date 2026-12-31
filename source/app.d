import std.stdio;

import bindbc.glfw;
import wgpu.api;
import wgpu_bindings;
import sc4.assets;
import sc4.game;
import sc4.loader;
import sc4.view;
import sc4.window;
import tgi : KnownType;

/// Run with `--list` to print every image record and exit.
int main(string[] args) {
  import std.algorithm : canFind, count;

  auto search = GameSearch.system;
  const gameFolder = search.find();
  if (gameFolder is null) {
    stderr.writeln("error: No SimCity 4 folder found. Set ", gameFolderVariable, " to the folder holding SimCity_1.dat.");
    return 1;
  }

  auto images = listImages(gameFolder, (string message) { stderr.writeln("warning: ", message); });
  if (args.canFind("--list")) foreach (image; images) writeln(image);
  writefln!"Found %d FSH textures and %d PNG images in %s"(
    images.count!(image => image.type == KnownType.fsh),
    images.count!(image => image.type == KnownType.png),
    gameFolder
  );
  stdout.flush();
  if (args.canFind("--list")) return 0;
  if (!images.length) {
    stderr.writeln("error: No images to show in ", gameFolder);
    return 1;
  }

  auto app = new App(images);

  auto adapter = app.instance.requestAdapter(app.surface, PowerPreference.lowPower);
  assert(adapter.ready, "Adapter instance was not initialized");

  auto device = adapter.requestDevice(adapter.limits);
  assert(device.ready, "Device is not ready");

  app.runEventLoop(device);
  app.destroy();
  return 0;
}

/// Shows one image at a time. Arrow keys flip through them; `+`, `-` and the mouse wheel zoom.
class App : Window {
  package Instance instance;

  private const ImageRecord[] images;
  private Loader loader;
  private Gallery gallery;
  /// The image on screen, which trails `gallery.index` while the wanted one is being decoded.
  private const(Loaded)* shown;
  private size_t shownIndex;
  private ubyte[] frame;
  private bool stale = true;

  this(const ImageRecord[] images) {
    this.instance = Instance.create();
    assert(instance.id, "Could not create WebGPU instance.");

    this.images = images;
    loader = new Loader(images);
    gallery = Gallery(images.length);

    const title = "Open SimCity 4";
    title.writeln;

    const width = 640;
    const height = 480;
    super(title, width, height, instance);
  }

  override void initialize(const Device device) {
    import std.process : environment;
    import wgpu.utils : valid;
    assert(device.valid);

    // Enable stack traces from Rust-land
    debug environment["RUST_BACKTRACE"] = "1";
  }

  override void resizeRenderTarget(const Device device, const int width, const int height) {
    import wgpu.utils : resize;
    assert(device.ready);
    if (width == 0 && height == 0) return;

    this.surface.resize(width, height);
    stale = true;
  }

  override void keyPressed(int key) {
    switch (key) {
      case GLFW_KEY_RIGHT: case GLFW_KEY_DOWN: gallery.next(); break;
      case GLFW_KEY_LEFT: case GLFW_KEY_UP: gallery.previous(); break;
      case GLFW_KEY_EQUAL: case GLFW_KEY_KP_ADD: gallery.zoomIn(); break;
      case GLFW_KEY_MINUS: case GLFW_KEY_KP_SUBTRACT: gallery.zoomOut(); break;
      default: return;
    }
    stale = true;
  }

  override void scrolled(double offset) {
    if (offset > 0) gallery.zoomIn();
    else if (offset < 0) gallery.zoomOut();
    stale = true;
  }

  override void render(const Device device) {
    import wgpu.utils : wrap;
    import std.conv : text;
    import std.typecons : Yes;

    update();

    auto swapChain = this.surface.getCurrentTexture();
    final switch (cast(SurfaceTextureStatus) swapChain.status) {
      case SurfaceTextureStatus.successOptimal:
      case SurfaceTextureStatus.successSuboptimal:
        // All good, could reconfigure the surface here if it is suboptimal.
        break;
      case SurfaceTextureStatus.error:
      case SurfaceTextureStatus.force32:
        throw new Error("Could not get swap chain texture: " ~ swapChain.status.text);
      case SurfaceTextureStatus.timeout:
      case SurfaceTextureStatus.outdated:
      case SurfaceTextureStatus.lost:
      case SurfaceTextureStatus.occluded:
        // Skip this frame, and re-configure surface.
        if (swapChain.texture !is null) wrap(swapChain.texture, this.surface.descriptor).release();
        auto size = this.size;
        this.resizeRenderTarget(device, size.width, size.height);
        return;
    }
    // TODO: Validate the texture descriptor is correct
    auto swapChainTexture = swapChain.texture.wrap(this.surface.descriptor);
    // The surface can only be reconfigured once this frame's handles are dropped.
    scope (exit) swapChainTexture.release();

    drawFrame();
    // The frame is composed on the CPU and copied straight to the surface.
    WGPUTexelCopyTextureInfo destination = { texture: swapChain.texture, aspect: WGPUTextureAspect_All };
    WGPUTexelCopyBufferLayout layout = { bytesPerRow: surface.config.width * 4, rowsPerImage: surface.config.height };
    WGPUExtent3D extent = { surface.config.width, surface.config.height, 1 };
    wgpuQueueWriteTexture(device.queue.id, &destination, frame.ptr, frame.length, &layout, &extent);

    auto encoder = device.createCommandEncoder();
    auto commandBuffer = encoder.finish();
    device.queue.submit(commandBuffer);
    device.poll(Yes.forceWait);
    this.surface.present();
  }

  /// Take up the wanted image once it has been decoded.
  private void update() {
    import std.format : format;

    const loaded = loader.poll(gallery.index);
    if (loaded is null || (shown !is null && shownIndex == gallery.index)) return;
    shown = loaded;
    shownIndex = gallery.index;
    stale = true;

    const description = format!"%s (%d of %d)"(
      describe(images[shownIndex], loaded.decoded), shownIndex + 1, images.length
    );
    this.title = "Open SimCity 4 - " ~ description;
    writeln(description);
    stdout.flush();
    if (loaded.error.length) stderr.writeln("error: ", description, ": ", loaded.error);
  }

  private void drawFrame() {
    const width = surface.config.width, height = surface.config.height;
    if (!stale && frame.length == size_t(width) * height * 4) return;
    frame.length = size_t(width) * height * 4;
    stale = false;

    if (shown is null) frame[] = 0;
    else {
      const image = shown.decoded.pictures.length ? shown.decoded.pictures[0] : placeholder;
      const scale = fitScale(image.width, image.height, width, height) * gallery.zoom;
      compose(image, scale, width, height, frame);
    }
    swapForSurface(frame);
  }

  /// Surfaces that store blue first need red and blue exchanged.
  private void swapForSurface(ubyte[] pixels) {
    import std.conv : to;

    const stored = cast(TextureFormat) surface.config.format;
    switch (stored) {
      case TextureFormat.bgra8Unorm: case TextureFormat.bgra8UnormSrgb: swapRedAndBlue(pixels); break;
      case TextureFormat.rgba8Unorm: case TextureFormat.rgba8UnormSrgb: break;
      default: throw new Error("Unsupported surface format: " ~ stored.to!string);
    }
  }
}
