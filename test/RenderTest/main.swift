// RenderTest: links mmtvl-mpv's MPVKit product and creates an OpenGL render context with each renderer
// MMTVL uses: "gpu-next" (Plex) and "gpu" (Live TV). Run by test/render-test.sh; exits 0 when both work.
import Foundation
import Libmpv
import OpenGL.GL3

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("render-test: FAIL: \(message)\n".utf8))
    exit(1)
}

// An offscreen OpenGL 3.2 core context, current on this thread.
func makeGLContext() -> CGLContextObj {
    let attributes: [CGLPixelFormatAttribute] = [
        kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(UInt32(kCGLOGLPVersion_3_2_Core.rawValue)),
        kCGLPFAAccelerated, kCGLPFAAllowOfflineRenderers,
        CGLPixelFormatAttribute(0),
    ]
    var pixelFormat: CGLPixelFormatObj?
    var count: GLint = 0
    guard CGLChoosePixelFormat(attributes, &pixelFormat, &count) == kCGLNoError, let pixelFormat else {
        fail("no OpenGL pixel format")
    }
    var context: CGLContextObj?
    guard CGLCreateContext(pixelFormat, nil, &context) == kCGLNoError, let context else {
        fail("no OpenGL context")
    }
    CGLSetCurrentContext(context)
    return context
}

private let openGL = CFBundleGetBundleWithIdentifier("com.apple.opengl" as CFString)

private func getProcAddress(_ ctx: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? {
    guard let name else { return nil }
    let symbol = CFStringCreateWithCString(kCFAllocatorDefault, name, CFStringBuiltInEncodings.ASCII.rawValue)
    return CFBundleGetFunctionPointerForName(openGL, symbol)
}

func property(_ mpv: OpaquePointer, _ name: String) -> String {
    guard let value = mpv_get_property_string(mpv, name) else { return "(none)" }
    defer { mpv_free(value) }
    return String(cString: value)
}

func makeRenderContext(_ mpv: OpaquePointer, renderer: String) -> Int32 {
    var initParams = mpv_opengl_init_params(get_proc_address: getProcAddress, get_proc_address_ctx: nil)
    var result: Int32 = 0
    var context: OpaquePointer?
    let apiType = strdup(MPV_RENDER_API_TYPE_OPENGL)
    let rendererName = strdup(renderer)
    defer { free(apiType); free(rendererName) }
    withUnsafeMutablePointer(to: &initParams) { initPointer in
        var params = [
            mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(apiType)),
            mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: UnsafeMutableRawPointer(initPointer)),
            mpv_render_param(type: MPV_RENDER_PARAM_RENDERER, data: UnsafeMutableRawPointer(rendererName)),
            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
        ]
        result = mpv_render_context_create(&context, mpv, &params)
    }
    if result >= 0, let context {
        // Draw one frame into a small framebuffer, so the renderer's shaders are compiled for real.
        var fbo: GLuint = 0, texture: GLuint = 0
        glGenTextures(1, &texture)
        glBindTexture(GLenum(GL_TEXTURE_2D), texture)
        glTexImage2D(GLenum(GL_TEXTURE_2D), 0, GL_RGBA8, 64, 64, 0, GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), nil)
        glGenFramebuffers(1, &fbo)
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
        glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), texture, 0)
        var target = mpv_opengl_fbo(fbo: Int32(fbo), w: 64, h: 64, internal_format: 0)
        var flip: Int32 = 1
        let renderResult = withUnsafeMutablePointer(to: &target) { fboPointer in
            withUnsafeMutablePointer(to: &flip) { flipPointer in
                var renderParams = [
                    mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: UnsafeMutableRawPointer(fboPointer)),
                    mpv_render_param(type: MPV_RENDER_PARAM_FLIP_Y, data: UnsafeMutableRawPointer(flipPointer)),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
                ]
                return mpv_render_context_render(context, &renderParams)
            }
        }
        print("render-test: \(renderer): render context created, one frame drawn (render returned \(renderResult))")
        mpv_render_context_free(context)
        glDeleteFramebuffers(1, &fbo)
        glDeleteTextures(1, &texture)
        if renderResult < 0 { return renderResult }
    }
    return result
}

guard let mpv = mpv_create() else { fail("mpv_create") }
mpv_set_option_string(mpv, "vo", "libmpv")
mpv_set_option_string(mpv, "terminal", "no")
mpv_set_option_string(mpv, "msg-level", "all=warn")
guard mpv_initialize(mpv) == 0 else { fail("mpv_initialize") }

let apiVersion = mpv_client_api_version()
print("render-test: client API \(apiVersion >> 16).\(apiVersion & 0xFFFF), MPV_RENDER_PARAM_RENDERER = \(MPV_RENDER_PARAM_RENDERER.rawValue)")
print("render-test: mpv-version \(property(mpv, "mpv-version")), ffmpeg-version \(property(mpv, "ffmpeg-version")), libass-version \(property(mpv, "libass-version"))")
let configuration = property(mpv, "mpv-configuration")
guard configuration.contains("-Dgpl=false") else { fail("mpv-configuration lacks -Dgpl=false") }

let gl = makeGLContext()
var failures = 0
for renderer in ["gpu-next", "gpu"] {
    let result = makeRenderContext(mpv, renderer: renderer)
    if result < 0 {
        FileHandle.standardError.write(Data("render-test: \(renderer): mpv_render_context_create failed: \(String(cString: mpv_error_string(result)))\n".utf8))
        failures += 1
    }
}
CGLSetCurrentContext(nil)
CGLDestroyContext(gl)
mpv_terminate_destroy(mpv)
if failures > 0 { fail("\(failures) renderer(s) failed") }
print("render-test: OK")
