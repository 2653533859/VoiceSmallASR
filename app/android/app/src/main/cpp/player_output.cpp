#include <android/native_window_jni.h>
#include <android/log.h>
#include <cstdint>
#include <dlfcn.h>
#include <jni.h>
#include <condition_variable>
#include <mutex>
#include <thread>

// 复用 media_kit 加载的 libmpv，仅在 Android 的 EGL 上下文不兼容时启用。
// 只声明 mpv/render.h 的稳定 C ABI 子集。Gradle 的播放器包不提供头文件。
namespace {
enum RenderParam {
    API_TYPE = 1, SKIP_RENDERING = 13, SW_SIZE = 17,
    SW_FORMAT = 18, SW_STRIDE = 19, SW_POINTER = 20,
};
struct Param { int type; void *data; };
struct mpv_handle;
struct mpv_render_context;
struct Renderer {
    void *lib = dlopen("libmpv.so", RTLD_NOW);
    mpv_render_context *context = nullptr;
    int (*create)(mpv_render_context **, mpv_handle *, Param *) = nullptr;
    void (*onUpdate)(mpv_render_context *, void (*)(void *), void *) = nullptr;
    uint64_t (*update)(mpv_render_context *) = nullptr;
    int (*render)(mpv_render_context *, Param *) = nullptr;
    void (*release)(mpv_render_context *) = nullptr;
    std::mutex lock;
    std::condition_variable changed;
    std::thread worker;
    bool pending = false;
    bool stop = false;
    ANativeWindow *surface = nullptr;

    bool init(mpv_handle *player) {
        if (!lib) return false;
        create = reinterpret_cast<decltype(create)>(dlsym(lib, "mpv_render_context_create"));
        onUpdate = reinterpret_cast<decltype(onUpdate)>(dlsym(lib, "mpv_render_context_set_update_callback"));
        update = reinterpret_cast<decltype(update)>(dlsym(lib, "mpv_render_context_update"));
        render = reinterpret_cast<decltype(render)>(dlsym(lib, "mpv_render_context_render"));
        release = reinterpret_cast<decltype(release)>(dlsym(lib, "mpv_render_context_free"));
        if (!create || !onUpdate || !update || !render || !release) return false;
        char api[] = "sw";
        Param params[] = {{API_TYPE, api}, {}};
        if (create(&context, player, params) < 0) {
            context = nullptr;
            return false;
        }
        worker = std::thread([this] { loop(); });
        onUpdate(context, [](void *ptr) {
            auto &self = *static_cast<Renderer *>(ptr);
            std::lock_guard<std::mutex> hold(self.lock);
            self.pending = true;
            self.changed.notify_one();
        }, this);
        return true;
    }

    // 回调只唤醒工作线程。未显示的多次通知合并，暂停时不轮询。
    void loop() {
        while (true) {
            ANativeWindow *window;
            {
                std::unique_lock<std::mutex> hold(lock);
                changed.wait(hold, [this] { return pending || stop; });
                if (stop) return;
                pending = false;
                window = surface;
                if (window) ANativeWindow_acquire(window);
            }
            update(context);
            ANativeWindow_Buffer frame{};
            const bool locked = window && ANativeWindow_lock(window, &frame, nullptr) == 0;
            if (locked && frame.bits && frame.stride >= frame.width &&
                (frame.format == WINDOW_FORMAT_RGBX_8888 || frame.format == WINDOW_FORMAT_RGBA_8888)) {
                int size[] = {frame.width, frame.height};
                size_t stride = static_cast<size_t>(frame.stride) * 4;
                char format[] = "rgb0";
                Param params[] = {{SW_SIZE, size}, {SW_FORMAT, format},
                                  {SW_STRIDE, &stride}, {SW_POINTER, frame.bits}, {}};
                const int ret = render(context, params);
                if (ret < 0) __android_log_print(ANDROID_LOG_ERROR, "VideoOutput", "mpv render: %d", ret);
            } else {
                // 后台释放 Surface 后继续消费帧，避免暂停、切片或退出等待渲染。
                int skip = 1;
                Param params[] = {{SKIP_RENDERING, &skip}, {}};
                render(context, params);
            }
            if (locked) ANativeWindow_unlockAndPost(window);
            if (window) ANativeWindow_release(window);
        }
    }
    ~Renderer() {
        if (context) {
            onUpdate(context, nullptr, nullptr);
            {
                std::lock_guard<std::mutex> hold(lock);
                stop = true;
                changed.notify_one();
            }
            worker.join();
            release(context);
        }
        if (surface) ANativeWindow_release(surface);
        if (lib) dlclose(lib);
    }
};

} // namespace

#define FN(name) Java_com_voicesmallasr_vsasr_1app_SoftwareOutput_##name
extern "C" JNIEXPORT jlong JNICALL FN(create)(JNIEnv *, jobject, jlong handle) {
    auto *output = new Renderer;
    if (output->init(reinterpret_cast<mpv_handle *>(handle))) return reinterpret_cast<jlong>(output);
    delete output;
    return 0;
}
extern "C" JNIEXPORT void JNICALL FN(connect)(JNIEnv *env, jobject, jlong handle, jobject surface) {
    auto *output = reinterpret_cast<Renderer *>(handle);
    auto *window = surface ? ANativeWindow_fromSurface(env, surface) : nullptr;
    if (window) ANativeWindow_setBuffersGeometry(window, 0, 0, WINDOW_FORMAT_RGBX_8888);
    std::lock_guard<std::mutex> hold(output->lock);
    if (output->surface) ANativeWindow_release(output->surface);
    output->surface = window;
    output->pending = true;
    output->changed.notify_one();
}
extern "C" JNIEXPORT void JNICALL FN(destroy)(JNIEnv *, jobject, jlong handle) {
    delete reinterpret_cast<Renderer *>(handle);
}
