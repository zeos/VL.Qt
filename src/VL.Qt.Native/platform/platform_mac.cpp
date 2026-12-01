// macOS implementation of platform.h. Private Qt API (setFrameless): QWindowPrivate, QHighDpi, QPlatformWindow; check
// on Qt updates (list: elements/elements.h).
// Plain C++ on purpose (no Objective-C): Qt's cocoa plugin owns NSApplication, its menu and the event pump;
// vlqt_app_process_events_for drains AppKit's queue through Qt's event dispatcher like any other event.
#include "platform/platform.h"
#include "app/app.h"
#include "app/log.h"

#include <QtCore/QByteArray>
#include <QtCore/QFileInfo>
#include <QtCore/QtGlobal>
#include <QtGui/QGuiApplication>
#include <QtGui/private/qhighdpiscaling_p.h>
#include <QtGui/private/qwindow_p.h>
#include <QtGui/qpa/qplatformwindow.h>
#include <QtQuick/QQuickWindow>

#include <cstdlib>
#include <cstring>
#include <pthread.h>

using vlqt::log::emitLog;

namespace vlqt::platform {

// Graphics: Qt Quick picks Metal on macOS by itself (QSG_RHI_BACKEND overrides), and the shaders carry MSL
// (CMakeLists.txt, qsb --msl 12), so nothing is forced here.
// Thread: AppKit works only on the main thread of the process. vvvv's console export runs its main loop there, so
// QGuiApplication is created on it; another host thread would crash at the first window inside AppKit. Qt's offscreen
// platform does not use AppKit and runs on any thread (the SmokeTest under dotnet test).
void prepareBeforeApp()
{
    const char* platform = std::getenv("QT_QPA_PLATFORM");
    const bool cocoa = !platform || std::strcmp(platform, "cocoa") == 0;
    if (cocoa && pthread_main_np() != 1) {
        emitLog(3, "vlqt.app", "VL.Qt on macOS must start on the main thread of the process: AppKit, which draws every "
                               "window, works only there. Start VL.Qt from the main loop of an exported console app, "
                               "or set QT_QPA_PLATFORM=offscreen for a run without windows.");
    }
}

void initAfterApp(QGuiApplication&)
{
}

// Same approach as on Linux (platform_linux.cpp): QWindow::setGeometry returns early for an unchanged rect, so the
// client rect goes to the platform window directly, frame exclusive.
void setFrameless(QQuickWindow& window, bool on, bool keepClientRect)
{
    const Qt::WindowFlags flags = on ? (window.flags() | Qt::FramelessWindowHint) : (window.flags() & ~Qt::FramelessWindowHint);
    const QRect client = window.geometry();
    window.setFlags(flags);
    if (!keepClientRect)
        return;
    if (window.geometry() != client)
        window.setGeometry(client);
    else if (QPlatformWindow* pw = window.handle()) {
        QWindowPrivate::get(&window)->positionPolicy = QWindowPrivate::WindowFrameExclusive;
        pw->setGeometry(QHighDpi::toNativeWindowGeometry(client, &window));
    }
}

// Resize first, then the frame position, so the last request is frame inclusive (as on Linux).
void setFrameGeometry(QQuickWindow& window, const QPoint& framePos, const QSize& size)
{
    window.resize(size);
    window.setFramePosition(framePos);
}

// Metal presents every frame through its drawable; nothing to add.
void endFramesLikePresent(QQuickWindow&)
{
}

// AppKit moves a fullscreen window into its own Space with an animation of about a second. Qt compares a new state
// with the native one, which changes only at the end: a request to leave during the animation into it is lost, and
// the window stays in the fullscreen Space (also after it is destroyed, where later windows open in it).
bool fullscreenAnimated()
{
    return true;
}

// libc environ (getenv): set before the process starts.
bool testSyntheticInputOnly()
{
    return qgetenv("VLQT_TEST_SYNTHETIC_INPUT") == "1";
}

// APFS and HFS+ ignore case by default, as Windows does.
QString pathKey(const QFileInfo& file)
{
    return file.canonicalFilePath().toLower();
}

} // namespace vlqt::platform

// Unload hook, as on Linux: at process exit the CLR is already gone when Qt's static destructors log. libvlqt.dylib's
// destructors run before those of QtCore (reverse dependency order), so cut the managed callback here. Exported apps
// end with _exit (ExportedApp.cs), which runs no destructors.
__attribute__((destructor)) static void vlqtUnload()
{
    vlqt::log::detach(true);
}
