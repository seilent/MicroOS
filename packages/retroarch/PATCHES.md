# RetroArch patches

The RPM is Fedora's `retroarch-1.22.0-20.fc44` source package with its three patches and one more. `retroarch.spec` is
Fedora's with these changes: the Name written out, Release gets `.microos`, Vendor MicroOS, no debuginfo, the patch.
`build.sh` makes the same changes to the spec in the source package and stops if the result differs. Only the main
`retroarch` RPM is kept, the one the Pocket MICRO 2 image installs.

| Patch | Upstream | Author |
|---|---|---|
| `0101-x11-answer-the-per-frame-window-poll-from-events.patch` | backport of `b5096ce522aa`, on master after 1.22.2 | LibretroAdmin |

RetroArch 1.22 asks the X server which window has the focus each time it reads an input, and waits for the answer, which
lowers the frame rate on the Pocket MICRO 2. With `0101` RetroArch takes the focus from the `FocusIn` and `FocusOut`
events of its window. The GLX, EGL and Vulkan contexts on X11 select these events. The window size is read once when the
window is mapped, then from `ConfigureNotify`.

The backport leaves out upstream's CI step, sample and comments. 1.22.0 has no `retro_atomic.h`, so the focus flag is a
plain `bool` like the flags beside it: with threaded video too, only the thread that reads the X events uses it.

`xvideo` and `xshm` do not select the focus events and do not need them: `xvideo` reports the window as focused while
it is mapped, `xshm` always. Fedora builds neither.

Goes once Fedora 44 ships a release with `b5096ce522aa` or carries the patch.
