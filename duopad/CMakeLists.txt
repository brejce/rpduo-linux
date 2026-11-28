cmake_minimum_required(VERSION 3.20)

# 交叉编译参数写死在这里：`cmake -B build && cmake --build build` 直接出 aarch64 二进制。
# 要编宿主版本就加 -DCMAKE_C_COMPILER_TARGET= -DCMAKE_CXX_COMPILER_TARGET= 并把 sysroot 指空。
set(DUOPAD_SYSROOT "${CMAKE_CURRENT_SOURCE_DIR}/../sysroot" CACHE PATH "aarch64 sysroot")

set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_C_COMPILER_TARGET aarch64-linux-gnu)
set(CMAKE_CXX_COMPILER_TARGET aarch64-linux-gnu)

# sysroot 里同时有头文件和库，clang 会自己补 --sysroot=
set(CMAKE_SYSROOT "${DUOPAD_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH "${DUOPAD_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)

# 链接器用 lld：不依赖 aarch64 的 gcc/binutils
set(CMAKE_EXE_LINKER_FLAGS_INIT "-fuse-ld=lld")

# pkg-config 只能看 sysroot 里的 .pc，否则会拿到宿主的 x86 路径
set(ENV{PKG_CONFIG_SYSROOT_DIR} "${DUOPAD_SYSROOT}")
set(ENV{PKG_CONFIG_LIBDIR}
    "${DUOPAD_SYSROOT}/usr/lib/pkgconfig:${DUOPAD_SYSROOT}/usr/share/pkgconfig")

project(duopad C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(PkgConfig REQUIRED)
pkg_check_modules(WAYLAND REQUIRED IMPORTED_TARGET wayland-client)
# X11 后端（--x11）：gamescope 只重画 XWayland 窗口，不重画 shm wayland 客户端
pkg_check_modules(X11 REQUIRED IMPORTED_TARGET x11 x11-xcb xcb)


# wayland-scanner 跑在宿主上，用宿主装的那个（sysroot 里的是 aarch64，不能执行）
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)

set(PROTO_DIR "${CMAKE_BINARY_DIR}/proto")
file(MAKE_DIRECTORY "${PROTO_DIR}")

# layer-shell 的 types 数组引用了 xdg_popup_interface，所以 xdg-shell 也得生成一份
set(XDG_SHELL_XML "${DUOPAD_SYSROOT}/usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml")
if(NOT EXISTS "${XDG_SHELL_XML}")
    set(XDG_SHELL_XML "/usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml")
endif()

# virtual-keyboard-unstable-v1.xml 还留在 protocols/ 里备查，但不再生成/链接：
# 输入走 uinput（src/input/），不需要 compositor 支持虚拟键盘协议。
set(PROTOCOLS
    "${CMAKE_CURRENT_SOURCE_DIR}/protocols/wlr-layer-shell-unstable-v1.xml"
    "${XDG_SHELL_XML}")

set(PROTO_SOURCES)
foreach(xml ${PROTOCOLS})
    get_filename_component(proto "${xml}" NAME_WE)
    set(header "${PROTO_DIR}/${proto}-client-protocol.h")
    set(code "${PROTO_DIR}/${proto}-protocol.c")
    add_custom_command(
        OUTPUT "${header}"
        COMMAND "${WAYLAND_SCANNER}" client-header "${xml}" "${header}"
        DEPENDS "${xml}"
        COMMENT "wayland-scanner client-header ${proto}")
    add_custom_command(
        OUTPUT "${code}"
        COMMAND "${WAYLAND_SCANNER}" private-code "${xml}" "${code}"
        DEPENDS "${xml}"
        COMMENT "wayland-scanner private-code ${proto}")
    list(APPEND PROTO_SOURCES "${header}" "${code}")
endforeach()

add_executable(duopad
    src/main.cpp
    src/wayland.cpp
    src/x11.cpp
    src/render.cpp
    src/layout.cpp
    src/keys.cpp
    src/touchpad.cpp
    src/input/haptics.cpp
    src/input/touch_evdev.cpp
    src/input/uinput_device.cpp
    src/input/uinput_kbd.cpp
    src/input/uinput_mouse.cpp
    ${PROTO_SOURCES})

target_include_directories(duopad PRIVATE "${PROTO_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/src")
target_link_libraries(duopad PRIVATE PkgConfig::WAYLAND m PkgConfig::X11)

# 生成出来的协议代码不跟着我们的告警等级走
# -Wno-comment：src/font_maple.h 是生成的，字形注释里有行尾反斜杠
target_compile_options(duopad PRIVATE
    $<$<COMPILE_LANGUAGE:CXX>:-Wall -Wextra -Wno-unused-parameter -Wno-comment>
    $<$<COMPILE_LANGUAGE:C>:-w>)
