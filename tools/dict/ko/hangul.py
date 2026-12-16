"""Hangul jamo helpers shared by the Korean dictionary build and analyzer.

Words are compared as strings of conjoining jamo (U+1100 initials, U+1161
vowels, U+11A8 finals), so a word can be split in the middle of a syllable:
간 = 가 + ᆫ, 갔어 = 가 + ᆻ어.
"""

S_BASE, L_BASE, V_BASE, T_BASE = 0xAC00, 0x1100, 0x1161, 0x11A7
N_V, N_T = 21, 28

# compatibility jamo (as written in dictionary endings like "-ㄴ다") -> final index
_COMPAT_FINAL = {
    'ㄱ': 1, 'ㄲ': 2, 'ㄳ': 3, 'ㄴ': 4, 'ㄵ': 5, 'ㄶ': 6, 'ㄷ': 7, 'ㄹ': 8,
    'ㄺ': 9, 'ㄻ': 10, 'ㄼ': 11, 'ㄽ': 12, 'ㄾ': 13, 'ㄿ': 14, 'ㅀ': 15,
    'ㅁ': 16, 'ㅂ': 17, 'ㅄ': 18, 'ㅅ': 19, 'ㅆ': 20, 'ㅇ': 21, 'ㅈ': 22,
    'ㅊ': 23, 'ㅋ': 24, 'ㅌ': 25, 'ㅍ': 26, 'ㅎ': 27,
}
_FINAL_COMPAT = {v: k for k, v in _COMPAT_FINAL.items()}


def is_syllable(c):
    return 0xAC00 <= ord(c) <= 0xD7A3


def jamo(s):
    """Decompose to conjoining jamo; compatibility consonants become finals."""
    out = []
    for c in s:
        o = ord(c)
        if 0xAC00 <= o <= 0xD7A3:
            i = o - S_BASE
            out.append(chr(L_BASE + i // (N_V * N_T)))
            out.append(chr(V_BASE + (i % (N_V * N_T)) // N_T))
            t = i % N_T
            if t:
                out.append(chr(T_BASE + t))
        elif c in _COMPAT_FINAL:
            out.append(chr(T_BASE + _COMPAT_FINAL[c]))
        else:
            out.append(c)
    return ''.join(out)


def compose(j):
    """Inverse of jamo(); a final with no syllable before it stays compatibility."""
    out = []
    i = 0
    while i < len(j):
        c = ord(j[i])
        if 0x1100 <= c <= 0x1112 and i + 1 < len(j) and 0x1161 <= ord(j[i + 1]) <= 0x1175:
            l, v = c - L_BASE, ord(j[i + 1]) - V_BASE
            t = 0
            if i + 2 < len(j) and 0x11A8 <= ord(j[i + 2]) <= 0x11C2:
                t = ord(j[i + 2]) - T_BASE
                i += 1
            out.append(chr(S_BASE + (l * N_V + v) * N_T + t))
            i += 2
        elif 0x11A8 <= c <= 0x11C2:
            out.append(_FINAL_COMPAT[c - T_BASE])
            i += 1
        else:
            out.append(j[i])
            i += 1
    return ''.join(out)


def parts(syl):
    i = ord(syl) - S_BASE
    return i // (N_V * N_T), (i % (N_V * N_T)) // N_T, i % N_T


def make(l, v, t=0):
    return chr(S_BASE + (l * N_V + v) * N_T + t)


# vowel indices: ㅏ ㅐ ㅑ ㅒ ㅓ ㅔ ㅕ ㅖ ㅗ ㅘ ㅙ ㅚ ㅛ ㅜ ㅝ ㅞ ㅟ ㅠ ㅡ ㅢ ㅣ
(A, AE, YA, YAE, EO, E, YEO, YE, O, WA, WAE, OE, YO, U, WO, WE, WI, YU,
 EU, UI, I) = range(21)
# final indices
T_L, T_B, T_S, T_SS, T_D, T_H = 8, 17, 19, 20, 7, 27
L_IEUNG = 11  # ㅇ initial
