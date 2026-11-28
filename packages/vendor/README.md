# Vendored plugins

Patched copies of pub.dev plugins, used through `dependency_overrides`.
Each change is marked with a `Nivio` comment.

| Plugin | Upstream version | Change |
|---|---|---|
| `device_screen_brightness` (also used by `packages/nivio_desktop`) | 2.0.0 | Android: doesn't apply the Kotlin Gradle Plugin (KGP) or pin AGP 8.11 in `buildscript`. Linux: sets the backlight through systemd-logind when the sysfs file isn't writable (`linux/device_screen_brightness_plugin.cc`) |
| `flutter_volume_controller` | 2.0.2 | Conditional `apply plugin: 'kotlin-android'` removed |
| `workmanager_android` | 0.10.9 | Conditional `apply plugin: 'kotlin-android'` removed |
| `media_kit_video` (used by `packages/nivio_desktop`) | 2.0.1 | Linux GPU video output on Flutter 3.38+ (`linux/video_output.cc`, `linux/texture_gl.cc`, `linux/include/media_kit_video/video_output.h`) |

## device_screen_brightness: Linux backlight without root

The Linux plugin writes `/sys/class/backlight/*/brightness`, which is owned by
root on most distributions, so setting the brightness failed with a permission
error. When that write is refused, the patch asks systemd-logind instead
(`org.freedesktop.login1.Session.SetBrightness`), which lets the user of the
active session set the backlight without root, as `brightnessctl` does. The
call is asynchronous so drags and scrolling don't wait on D-Bus.

## media_kit_video: Linux GPU output

Flutter 3.38+ (3.50 included) owns its EGL contexts and leaves none current on
the platform thread, where media_kit creates its video output. 2.0.1 found no
EGL display there, logged `EGL display or context is invalid.` and fell back to
software rendering, which can't use zero-copy hardware decoding (`hwdec=vaapi`
fell back to the CPU). The patch:

- takes the EGL display from GDK's Wayland/X11 display with
  `eglGetPlatformDisplayEXT` when none is current (EGL returns the same display
  Flutter uses, so the shared EGLImages keep working) and picks an ES2 RGBA8
  config itself;
- releases media_kit's context after setup and teardown instead of
  "restoring" a context that was never current, so the raster thread can make
  it current;
- clears GTK's own GL context (GLX on X11) around those calls, which otherwise
  makes `eglMakeCurrent` fail with `EGL_BAD_ACCESS`.

Upstream: media-kit issue #1404 and PR #1466 (open). Delete the copy once a
media_kit_video release includes the fix.

## Why

The app builds with AGP 9's built-in Kotlin (`android.builtInKotlin=true`).
Flutter's Gradle plugin scans each plugin's build file as text. Any
`apply plugin: 'kotlin-android'` line counts, even one inside an `if` that
never runs, and Flutter prints "Your app uses the following plugins that
apply Kotlin Gradle Plugin". It says future versions will fail such builds.
When built-in Kotlin is off, Flutter applies KGP to plugins itself, so
dropping the line is safe either way.

## When to remove

Delete a copy, and its override in `packages/nivio_mobile/pubspec.yaml`,
once a release of that plugin no longer applies KGP in its
`android/build.gradle`.
