// Minimal libvips bindings.
// Keep this small and focused on the operations we need (load/autorot/resize/crop/save).

package vips_ffi

@C
public struct VipsImage {
    init() {
        throw Exception("type should not be inited")
    }
}

public type VipsImagePtr = CPointer<VipsImage>

foreign func vips_init(argv0: CString): Int32

foreign func vips_shutdown(): Unit

foreign func vips_error_buffer(): CString

foreign func vips_error_clear(): Unit

// Load image from file. Options are passed as a NULL-terminated varargs list.
foreign func vips_image_new_from_file(filename: CString, ...): VipsImagePtr

// Create an owned image by copying an interleaved pixel buffer.
foreign func vips_image_new_from_memory_copy(data: CPointer<Unit>, size: UIntNative, width: Int32, height: Int32,
    bands: Int32, format: Int32): VipsImagePtr

foreign func vips_image_get_width(image: VipsImagePtr): Int32

foreign func vips_image_get_height(image: VipsImagePtr): Int32

foreign func vips_image_get_bands(image: VipsImagePtr): Int32

// Auto-rotate using image metadata (EXIF orientation, etc).
foreign func vips_autorot(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, ...): Int32

// Resize by a scale factor.
foreign func vips_resize(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, scale: Float64, ...): Int32

// Gaussian blur with sigma in pixels (vips_gaussblur, convolution.h)。
foreign func vips_gaussblur(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, sigma: Float64, ...): Int32

// Crop/extract.
foreign func vips_extract_area(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, left: Int32, top: Int32, width: Int32,
    height: Int32, ...): Int32

// Extract a single band from a multi-band image.
foreign func vips_extract_band(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, band: Int32, ...): Int32

// Render text via Pango.
// Signature: int vips_text(VipsImage **out, const char *text, ...)
foreign func vips_text(out: CPointer<VipsImagePtr>, text: CString, ...): Int32

// Colorspace conversion (we use sRGB for a stable pixel space).
public const VIPS_INTERPRETATION_sRGB: Int32 = 22
public const VIPS_FORMAT_UCHAR: Int32 = 0

foreign func vips_colourspace(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, space: Int32, ...): Int32

// Embedded ICC profile -> output profile (we always target sRGB).
// Signature: int vips_icc_transform(VipsImage *in, VipsImage **out, const char *output_profile, ...)
foreign func vips_icc_transform(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, outputProfile: CString, ...): Int32

// Whether the image carries a metadata field (used to detect icc-profile-data).
foreign func vips_image_get_typeof(image: VipsImagePtr, name: CString): UInt64

// Cast to 8-bit unsigned.
foreign func vips_cast_uchar(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, ...): Int32

// Join constant bands (used to add alpha=255).
foreign func vips_bandjoin_const1(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, c: Float64, ...): Int32

// Join bands from multiple images (used to expand GREY -> RGB by replication).
foreign func vips_bandjoin(_in: CPointer<VipsImagePtr>, out: CPointer<VipsImagePtr>, n: Int32, ...): Int32

// Save image to file; writer chosen by filename extension (.avif, .png, ...).
foreign func vips_image_write_to_file(image: VipsImagePtr, filename: CString, ...): Int32

// Write pixels to memory (caller frees with g_free).
foreign func vips_image_write_to_memory(image: VipsImagePtr, size: CPointer<UIntNative>): CPointer<Unit>

// libvips objects are GObjects; unref to release.
foreign func g_object_unref(obj: CPointer<Unit>): Unit

foreign func g_free(mem: CPointer<Unit>): Unit

// libvips 全局并发度（vips_concurrency_set）：控制 vips 内部线程池大小，避免与
// 应用层多个解码 worker 叠加造成 CPU 过度订阅（见 client-next P1.6 流水线）。
foreign func vips_concurrency_set(n: Int32): Unit

/**
 * Public wrapper API.
 *
 * Cangjie currently disallows exporting `foreign func` directly across packages,
 * so we expose a tiny wrapper surface as regular `public` functions.
 */
public class VipsApi {
    public static func initialize(argv0: CString): Int32 {
        return unsafe { vips_init(argv0) }
    }

    // libvips 内部并发度：n <= 0 恢复默认。应在 vips_init 成功后调用一次。
    public static func setConcurrency(n: Int32): Unit {
        unsafe { vips_concurrency_set(n) }
    }

    public static func shutdown(): Unit {
        unsafe { vips_shutdown() }
    }

    public static func takeErrorString(): String {
        var s = ""
        try {
            let p = unsafe { vips_error_buffer() }
            if (!p.isNull()) {
                s = unsafe { p.toString() }
            }
            unsafe { vips_error_clear() }
        } catch (_: Exception) {}
        return s
    }

    public static func imageNewFromFile(filename: CString): VipsImagePtr {
        return unsafe { vips_image_new_from_file(filename, CPointer<Unit>()) }
    }

    /**
     * Copies an interleaved RGBA byte buffer into a Vips image.
     *
     * The copy makes the returned image independent from the caller's pinned array.
     */
    public static func imageNewFromRgbaMemory(data: CPointer<Unit>, size: UIntNative, width: Int32, height: Int32): VipsImagePtr {
        return unsafe { vips_image_new_from_memory_copy(data, size, width, height, 4, VIPS_FORMAT_UCHAR) }
    }

    public static func imageWidth(image: VipsImagePtr): Int32 {
        return unsafe { vips_image_get_width(image) }
    }

    public static func imageHeight(image: VipsImagePtr): Int32 {
        return unsafe { vips_image_get_height(image) }
    }

    public static func imageBands(image: VipsImagePtr): Int32 {
        return unsafe { vips_image_get_bands(image) }
    }

    public static func autorot(_in: VipsImagePtr, out: CPointer<VipsImagePtr>): Int32 {
        return unsafe { vips_autorot(_in, out, CPointer<Unit>()) }
    }

    public static func resize(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, scale: Float64): Int32 {
        return unsafe { vips_resize(_in, out, scale, CPointer<Unit>()) }
    }

    public static func gaussblur(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, sigma: Float64): Int32 {
        return unsafe { vips_gaussblur(_in, out, sigma, CPointer<Unit>()) }
    }

    public static func extractArea(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, left: Int32, top: Int32,
        width: Int32, height: Int32): Int32 {
        return unsafe { vips_extract_area(_in, out, left, top, width, height, CPointer<Unit>()) }
    }

    public static func extractBand(_in: VipsImagePtr, out: CPointer<VipsImagePtr>, band: Int32): Int32 {
        return unsafe { vips_extract_band(_in, out, band, CPointer<Unit>()) }
    }

    // VipsIntent: PERCEPTUAL=0, RELATIVE=1, SATURATION=2, ABSOLUTE=3.
    // Profiles derived from non-XYZ encodings (e.g. JPEG XL's XYB_Per) only
    // implement perceptual tables; other intents silently return the input.
    private static let ICC_INTENT_PERCEPTUAL: Int32 = 0

    // Wrap values (best-effort, matches libvips enum order).
    private static let TEXT_WRAP_WORD: Int32 = 0
    private static let TEXT_WRAP_CHAR: Int32 = 1

    /**
     * Render text to an image using libvips/pango.
     *
     * `maxWidth`/`maxHeight` are limits; the output can be smaller.
     * When `rgba` is true, output is 4-band RGBA (transparent background).
     */
    public static func text(
        out: CPointer<VipsImagePtr>,
        text: CString,
        font: CString,
        maxWidth: Int32,
        maxHeight: Int32,
        rgba: Bool,
        wrapChar: Bool,
        lineSpacing: Int32
    ): Int32 {
        // libvips uses name/value varargs, terminated by NULL.
        let kFont = unsafe { LibC.mallocCString("font") }
        let kWidth = unsafe { LibC.mallocCString("width") }
        let kHeight = unsafe { LibC.mallocCString("height") }
        let kRgba = unsafe { LibC.mallocCString("rgba") }
        let kWrap = unsafe { LibC.mallocCString("wrap") }
        let kSpacing = unsafe { LibC.mallocCString("spacing") }
        let wrap = if (wrapChar) {
            TEXT_WRAP_CHAR
        } else {
            TEXT_WRAP_WORD
        }
        let rgbaI = if (rgba) {
            1i32
        } else {
            0i32
        }
        try {
            return unsafe {
                vips_text(
                    out,
                    text,
                    kFont,
                    font,
                    kWidth,
                    maxWidth,
                    kHeight,
                    maxHeight,
                    kRgba,
                    rgbaI,
                    kWrap,
                    wrap,
                    kSpacing,
                    lineSpacing,
                    CPointer<Unit>()
                )
            }
        } finally {
            unsafe {
                LibC.free(kSpacing)
                LibC.free(kWrap)
                LibC.free(kRgba)
                LibC.free(kHeight)
                LibC.free(kWidth)
                LibC.free(kFont)
            }
        }
    }

    public static func colourspaceSRgb(_in: VipsImagePtr, out: CPointer<VipsImagePtr>): Int32 {
        return unsafe { vips_colourspace(_in, out, VIPS_INTERPRETATION_sRGB, CPointer<Unit>()) }
    }

    /**
     * True when the image carries an embedded ICC profile.
     *
     * Decoders (libjpeg via libvips) tag such images as sRGB anyway, so
     * `colourspaceSRgb` cannot tell them apart from plain sRGB and would be a
     * no-op. Callers must consult this before deciding whether an explicit ICC
     * transform is required.
     */
    public static func hasIccProfile(image: VipsImagePtr): Bool {
        let kIcc = unsafe { LibC.mallocCString("icc-profile-data") }
        try {
            return unsafe { vips_image_get_typeof(image, kIcc) } != 0u64
        } finally {
            unsafe { LibC.free(kIcc) }
        }
    }

    /**
     * Transform pixels from the embedded ICC profile into sRGB.
     *
     * Always uses the perceptual intent: embedded profiles produced from
     * non-XYZ based encodings (e.g. JPEG XL's `XYB_Per`) only implement
     * perceptual tables, and every other intent silently falls back to the
     * untransformed pixels.
     */
    public static func iccTransformToSrgb(_in: VipsImagePtr, out: CPointer<VipsImagePtr>): Int32 {
        let kOut = unsafe { LibC.mallocCString("srgb") }
        let kIntent = unsafe { LibC.mallocCString("intent") }
        try {
            return unsafe { vips_icc_transform(_in, out, kOut, kIntent, ICC_INTENT_PERCEPTUAL, CPointer<Unit>()) }
        } finally {
            unsafe {
                LibC.free(kIntent)
                LibC.free(kOut)
            }
        }
    }

    public static func castUChar(_in: VipsImagePtr, out: CPointer<VipsImagePtr>): Int32 {
        return unsafe { vips_cast_uchar(_in, out, CPointer<Unit>()) }
    }

    public static func bandjoinConstAlpha255(_in: VipsImagePtr, out: CPointer<VipsImagePtr>): Int32 {
        return unsafe { vips_bandjoin_const1(_in, out, 255.0, CPointer<Unit>()) }
    }

    public static func bandjoin(images: CPointer<VipsImagePtr>, out: CPointer<VipsImagePtr>, n: Int32): Int32 {
        return unsafe { vips_bandjoin(images, out, n, CPointer<Unit>()) }
    }

    public static func writeToFile(image: VipsImagePtr, filename: CString): Int32 {
        return unsafe { vips_image_write_to_file(image, filename, CPointer<Unit>()) }
    }

    public static func writeToMemory(image: VipsImagePtr, outSize: CPointer<UIntNative>): CPointer<Unit> {
        return unsafe { vips_image_write_to_memory(image, outSize) }
    }

    public static func free(mem: CPointer<Unit>): Unit {
        if (!mem.isNull()) {
            unsafe { g_free(mem) }
        }
    }

    public static func unref(image: VipsImagePtr): Unit {
        if (!image.isNull()) {
            unsafe { g_object_unref(CPointer<Unit>(image)) }
        }
    }
}
