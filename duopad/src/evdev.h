// 用到的 Linux evdev 键码（linux/input-event-codes.h）。uinput 写 EV_KEY 用的就是这套码，
// 不是 X11 keysym。
#pragma once

#include <cstdint>

enum : uint16_t {
    EV_ESC = 1, EV_1 = 2, EV_2 = 3, EV_3 = 4, EV_4 = 5, EV_5 = 6,
    EV_6 = 7, EV_7 = 8, EV_8 = 9, EV_9 = 10, EV_0 = 11,
    EV_MINUS = 12, EV_EQUAL = 13, EV_BACKSPACE = 14, EV_TAB = 15,
    EV_Q = 16, EV_W = 17, EV_E = 18, EV_R = 19, EV_T = 20, EV_Y = 21,
    EV_U = 22, EV_I = 23, EV_O = 24, EV_P = 25,
    EV_LEFTBRACE = 26, EV_RIGHTBRACE = 27, EV_ENTER = 28, EV_LEFTCTRL = 29,
    EV_A = 30, EV_S = 31, EV_D = 32, EV_F = 33, EV_G = 34, EV_H = 35,
    EV_J = 36, EV_K = 37, EV_L = 38, EV_SEMICOLON = 39, EV_APOSTROPHE = 40,
    EV_GRAVE = 41, EV_LEFTSHIFT = 42, EV_BACKSLASH = 43,
    EV_Z = 44, EV_X = 45, EV_C = 46, EV_V = 47, EV_B = 48, EV_N = 49, EV_M = 50,
    EV_COMMA = 51, EV_DOT = 52, EV_SLASH = 53, EV_RIGHTSHIFT = 54,
    EV_LEFTALT = 56, EV_SPACE = 57,
    EV_UP = 103, EV_LEFT = 105, EV_RIGHT = 106, EV_DOWN = 108,
    EV_DELETE = 111,
};
