//
//  AndroidTLBridge.swift
//  Note's (StikKit)
//
//  Pont Swift vers le runtime natif du translation layer : le code C de
//  Husk 3.4 (src/translation-layer + src/translation-layer-next, licence
//  GPL-2.0-or-later) est compilé dans LiveContainerSwiftUI comme dépendance
//  de build (archive 3.4 vérifiée par SHA-256 dans build.yml) ; les symboles
//  sont liés directement, sans en-tête dans le bridging header, pour que le
//  type-check isolé de StikKit continue de fonctionner.
//
//  researched: yes — sources : Husk 3.4 (src/translation-layer-next/
//  husk-tl-unity-app.h, src/translation-layer/husk-tl.h,
//  src/app/Husk/TLUnityView.swift, TranslationLayer.swift).
//

import Foundation

// MARK: - États du runtime natif (husk-tl-unity-app.h)

enum TLUnityState {
    static let idle: Int32 = 0
    static let starting: Int32 = 1
    static let running: Int32 = 2
    static let failed: Int32 = 3
    static let ended: Int32 = 4
}

/// Miroir de husk_unity_perf (husk-tl-unity-app.h).
struct TLUnityPerf {
    var fps: Double = 0
    var mean_ms: Double = 0
    var max_ms: Double = 0
}

// MARK: - Types de rappel C

typealias TLUnityKeyboardHandler = @convention(c) (Int32, Int32) -> Void
typealias TLActionHandler = @convention(c) (Int32) -> Void
typealias TLTextHandler = @convention(c) (UnsafePointer<CChar>?) -> Void
typealias TLVoidHandler = @convention(c) () -> Void
typealias TLJavaKeyboardHandler = @convention(c) (Int32, Int32, Int32) -> Void
typealias TLJavaClipboardGet = @convention(c) () -> UnsafeMutablePointer<CChar>?
typealias TLJavaOrientationHandler = @convention(c) (Int32) -> Void
typealias TLJavaPickerHandler = @convention(c) (UnsafePointer<CChar>?, Int32) -> Void

// MARK: - Runtime natif : lancement des moteurs (husk-tl-unity-app.h)

// Note : les paramètres `void *metal_layer` sont passés en pointeur brut
// (CAMetalLayer retenu par la vue).

@_silgen_name("husk_unity_launch")
func husk_unity_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                       _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                       _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_cocos_launch")
func husk_cocos_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                       _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                       _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_gameactivity_launch")
func husk_gameactivity_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                              _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                              _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_sdl_launch")
func husk_sdl_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                     _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                     _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_ue4_launch")
func husk_ue4_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                     _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                     _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_godot_launch")
func husk_godot_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                       _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                       _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_gta_launch")
func husk_gta_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                     _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                     _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_gamemaker_launch")
func husk_gamemaker_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                           _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                           _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_flutter_launch")
func husk_flutter_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                         _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                         _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_java_launch")
func husk_java_launch(_ apk: UnsafePointer<CChar>?, _ data_dir: UnsafePointer<CChar>?,
                      _ metal_layer: UnsafeMutableRawPointer?, _ width: Int32, _ height: Int32,
                      _ angle_dylib: UnsafePointer<CChar>?, _ ca_bundle: UnsafePointer<CChar>?) -> Bool

@_silgen_name("husk_ue4_set_vulkan")
func husk_ue4_set_vulkan(_ dylib: UnsafePointer<CChar>?)

@_silgen_name("husk_cocos_set_geode")
func husk_cocos_set_geode(_ release_zip: UnsafePointer<CChar>?, _ launcher_apk: UnsafePointer<CChar>?)

// MARK: - Préparation de l'app (husk-tl-unity-app.h)

@_silgen_name("husk_native_set_extra_fonts")
func husk_native_set_extra_fonts(_ dir: UnsafePointer<CChar>?)

@_silgen_name("husk_native_set_system_files")
func husk_native_set_system_files(_ cacerts_dir: UnsafePointer<CChar>?, _ fonts_root: UnsafePointer<CChar>?)

@_silgen_name("husk_native_add_package")
func husk_native_add_package(_ apk: UnsafePointer<CChar>?)

@_silgen_name("husk_native_set_shared_storage")
func husk_native_set_shared_storage(_ dir: UnsafePointer<CChar>?)

@_silgen_name("husk_native_loaded_apk")
func husk_native_loaded_apk() -> UnsafePointer<CChar>?

@_silgen_name("husk_native_unload")
func husk_native_unload()

@_silgen_name("husk_native_wants_controller")
func husk_native_wants_controller() -> Bool

@_silgen_name("husk_sdl_set_safe_insets")
func husk_sdl_set_safe_insets(_ left: Int32, _ top: Int32, _ right: Int32, _ bottom: Int32)

@_silgen_name("husk_sdl_apk_is_portrait")
func husk_sdl_apk_is_portrait(_ apk: UnsafePointer<CChar>?) -> Int32

@_silgen_name("husk_apk_orientation")
func husk_apk_orientation(_ apk: UnsafePointer<CChar>?) -> Int32

@_silgen_name("husk_apk_is_game")
func husk_apk_is_game(_ apk: UnsafePointer<CChar>?) -> Int32

@_silgen_name("husk_gamemaker_orientation")
func husk_gamemaker_orientation(_ apk: UnsafePointer<CChar>?) -> Int32

// MARK: - État, tactiles, statistiques

@_silgen_name("husk_unity_state")
func husk_unity_state() -> Int32

@_silgen_name("husk_unity_frames")
func husk_unity_frames() -> UInt

@_silgen_name("husk_unity_perf_snapshot")
func husk_unity_perf_snapshot(_ out: UnsafeMutablePointer<TLUnityPerf>?)

@_silgen_name("husk_unity_touch")
func husk_unity_touch(_ phase: Int32, _ id: Int32, _ x: Float, _ y: Float)

@_silgen_name("husk_unity_set_paused")
func husk_unity_set_paused(_ paused: Bool)

// MARK: - Claviers et texte

@_silgen_name("husk_unity_set_keyboard_handler")
func husk_unity_set_keyboard_handler(_ handler: TLUnityKeyboardHandler?)

@_silgen_name("husk_unity_insert_text")
func husk_unity_insert_text(_ utf8: UnsafePointer<CChar>?)

@_silgen_name("husk_unity_delete_backward")
func husk_unity_delete_backward()

@_silgen_name("husk_unity_finish_text")
func husk_unity_finish_text(_ done: Int32)

@_silgen_name("husk_unity_text")
func husk_unity_text(_ out: UnsafeMutablePointer<CChar>?, _ cap: UInt)

@_silgen_name("husk_ga_set_keyboard_handler")
func husk_ga_set_keyboard_handler(_ handler: TLActionHandler?)

@_silgen_name("husk_ga_insert_text")
func husk_ga_insert_text(_ utf8: UnsafePointer<CChar>?)

@_silgen_name("husk_ga_delete_backward")
func husk_ga_delete_backward()

@_silgen_name("husk_ga_editor_action")
func husk_ga_editor_action()

@_silgen_name("husk_ga_text")
func husk_ga_text(_ out: UnsafeMutablePointer<CChar>?, _ cap: UInt)

@_silgen_name("husk_sdl_set_keyboard_handler")
func husk_sdl_set_keyboard_handler(_ handler: TLActionHandler?)

@_silgen_name("husk_sdl_commit_text")
func husk_sdl_commit_text(_ utf8: UnsafePointer<CChar>?)

@_silgen_name("husk_sdl_key")
func husk_sdl_key(_ keycode: Int32, _ down: Int32)

@_silgen_name("husk_cocos_set_keyboard_handler")
func husk_cocos_set_keyboard_handler(_ handler: TLActionHandler?)

@_silgen_name("husk_cocos_insert_text")
func husk_cocos_insert_text(_ utf8: UnsafePointer<CChar>?)

@_silgen_name("husk_cocos_delete_backward")
func husk_cocos_delete_backward()

@_silgen_name("husk_cocos_request_text")
func husk_cocos_request_text(_ cb: TLTextHandler?)

@_silgen_name("husk_cocos_set_open_url_handler")
func husk_cocos_set_open_url_handler(_ handler: TLTextHandler?)

// MARK: - Applications Java (runtime Dalvik de Husk)

@_silgen_name("husk_java_set_runtime")
func husk_java_set_runtime(_ root: UnsafePointer<CChar>?, _ density: Float)

@_silgen_name("husk_java_back")
func husk_java_back()

@_silgen_name("husk_java_set_host")
func husk_java_set_host(_ keyboard: TLJavaKeyboardHandler?, _ set_clipboard: TLTextHandler?,
                        _ get_clipboard: TLJavaClipboardGet?, _ share: TLTextHandler?,
                        _ orientation: TLJavaOrientationHandler?)

@_silgen_name("husk_java_set_insets")
func husk_java_set_insets(_ left: Int32, _ top: Int32, _ right: Int32, _ bottom: Int32, _ keyboard: Int32)

/// Note's 2.10.1 : taille réelle de la vue (pixels) pour le compositeur du moteur Java.
@_silgen_name("tl_javaapp_set_view")
func husk_java_set_view(_ width: Int32, _ height: Int32)

@_silgen_name("husk_java_set_night_mode")
func husk_java_set_night_mode(_ night: Int32)

@_silgen_name("husk_java_insert_text")
func husk_java_insert_text(_ utf8: UnsafePointer<CChar>?)

@_silgen_name("husk_java_delete_backward")
func husk_java_delete_backward()

@_silgen_name("husk_java_text_action")
func husk_java_text_action()

@_silgen_name("husk_java_keyboard_closed")
func husk_java_keyboard_closed()

@_silgen_name("husk_java_set_document_picker")
func husk_java_set_document_picker(_ pick: TLJavaPickerHandler?)

@_silgen_name("husk_java_documents_picked")
func husk_java_documents_picked(_ paths: UnsafePointer<UnsafePointer<CChar>>?, _ n: Int32)

@_silgen_name("husk_java_web_attach")
func husk_java_web_attach(_ screen_view: UnsafeMutableRawPointer?, _ container: UnsafeMutableRawPointer?,
                          _ scale: Float, _ fresh: Int32)

@_silgen_name("husk_java_web_hit")
func husk_java_web_hit(_ x: Float, _ y: Float) -> Int32

// MARK: - Applications Flutter

@_silgen_name("husk_flutter_set_pixel_ratio")
func husk_flutter_set_pixel_ratio(_ ratio: Float)

@_silgen_name("husk_flutter_set_insets")
func husk_flutter_set_insets(_ top: Int32, _ right: Int32, _ bottom: Int32, _ left: Int32)

@_silgen_name("husk_flutter_resize")
func husk_flutter_resize(_ width: Int32, _ height: Int32)

@_silgen_name("husk_flutter_set_keyboard_handler")
func husk_flutter_set_keyboard_handler(_ handler: TLUnityKeyboardHandler?)

@_silgen_name("husk_flutter_insert_text")
func husk_flutter_insert_text(_ utf8: UnsafePointer<CChar>?)

@_silgen_name("husk_flutter_delete_backward")
func husk_flutter_delete_backward()

@_silgen_name("husk_flutter_text_action")
func husk_flutter_text_action()

@_silgen_name("husk_flutter_text_multiline")
func husk_flutter_text_multiline() -> Bool

@_silgen_name("husk_flutter_set_keyboard_inset")
func husk_flutter_set_keyboard_inset(_ bottom: Int32)

@_silgen_name("husk_flutter_back")
func husk_flutter_back()

@_silgen_name("husk_flutter_set_close_handler")
func husk_flutter_set_close_handler(_ handler: TLVoidHandler?)

// MARK: - Analyse d'APK et journal (husk-tl.h / husk-tl-load.c)

@_silgen_name("husk_tl_scan")
func husk_tl_scan(_ paths: UnsafePointer<UnsafePointer<CChar>>?, _ count: Int32) -> UnsafeMutablePointer<CChar>?

@_silgen_name("husk_tl_free")
func husk_tl_free(_ p: UnsafeMutableRawPointer?)

@_silgen_name("husk_tl_attempt_log")
func husk_tl_attempt_log() -> UnsafeMutablePointer<CChar>?
