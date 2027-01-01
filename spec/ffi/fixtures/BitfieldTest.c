/*
 * Copyright (c) 2026 Ruby FFI project contributors
 *
 * For licensing, see LICENSE.SPECS
 */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

/*
 * Defines functions that let the specs compare a struct with its FFI layout.
 * There is no way to get the address of a bitfield, so the specs set one member
 * at a time and look at the memory instead.
 */
#define BITFIELD_TEST(name, setters, getters)                                 \
    struct name##_alignment { signed char c; name s; };                              \
    int bitfield_##name##_size(void) { return (int) sizeof(name); }           \
    int bitfield_##name##_alignment(void) {                                   \
        return (int) offsetof(struct name##_alignment, s);                    \
    }                                                                         \
    void bitfield_##name##_set(name *s, int member, long long value) {        \
        switch (member) { setters }                                           \
    }                                                                         \
    long long bitfield_##name##_get(name *s, int member) {                    \
        switch (member) { getters }                                           \
        return 0;                                                             \
    }

#define SET(index, type, member) case index: s->member = (type) value; break;
#define GET(index, member) case index: return (long long) s->member;

typedef enum { BITFIELD_LOW, BITFIELD_MIDDLE, BITFIELD_HIGH = 3 } bitfield_level;

/* Fit in one integer */
typedef struct { unsigned int a : 3; int b : 5; unsigned int c : 24; } bits_simple;
BITFIELD_TEST(bits_simple,
    SET(0, unsigned int, a) SET(1, int, b) SET(2, unsigned int, c),
    GET(0, a) GET(1, b) GET(2, c))

/* FFI's :char is signed, but C's is not everywhere.
   Share an integer with the members next to them, except with MSVC */
typedef struct { signed char a; unsigned int b : 7; unsigned int c : 9; signed char d; int e; } bits_between;
BITFIELD_TEST(bits_between,
    SET(0, signed char, a) SET(1, unsigned int, b) SET(2, unsigned int, c) SET(3, signed char, d) SET(4, int, e),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d) GET(4, e))

/* Do not fit in the rest of the integer */
typedef struct { unsigned int a : 20; unsigned int b : 20; unsigned char c : 5; unsigned char d : 5; } bits_overflow;
BITFIELD_TEST(bits_overflow,
    SET(0, unsigned int, a) SET(1, unsigned int, b) SET(2, unsigned char, c) SET(3, unsigned char, d),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d))

/* MSVC starts a new integer when the size of the type changes */
typedef struct { unsigned char a : 3; unsigned short b : 9; unsigned int c : 2; long long d : 40; unsigned long long e : 64; } bits_types;
BITFIELD_TEST(bits_types,
    SET(0, unsigned char, a) SET(1, unsigned short, b) SET(2, unsigned int, c) SET(3, long long, d) SET(4, unsigned long long, e),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d) GET(4, e))

/* long does not have the same size everywhere */
typedef struct { signed char a; long b : 9; unsigned long c : 20; void *d; } bits_long;
BITFIELD_TEST(bits_long,
    SET(0, signed char, a) SET(1, long, b) SET(2, unsigned long, c) case 3: s->d = (void *) (intptr_t) value; break;,
    GET(0, a) GET(1, b) GET(2, c) case 3: return (long long) (intptr_t) s->d;)

typedef struct { unsigned int a : 3; unsigned int : 6; unsigned int b : 4; unsigned int : 0; unsigned int c : 2; } bits_unnamed;
BITFIELD_TEST(bits_unnamed,
    SET(0, unsigned int, a) SET(1, unsigned int, b) SET(2, unsigned int, c),
    GET(0, a) GET(1, b) GET(2, c))

/* Whether the unnamed bitfields affect the alignment depends on the platform */
typedef struct { signed char a; int : 5; signed char b; short : 0; signed char c; } bits_unnamed_alignment;
BITFIELD_TEST(bits_unnamed_alignment,
    SET(0, signed char, a) SET(1, signed char, b) SET(2, signed char, c),
    GET(0, a) GET(1, b) GET(2, c))

typedef struct { bool a : 1; bitfield_level b : 3; bool c : 1; int d; } bits_converted;
BITFIELD_TEST(bits_converted,
    SET(0, bool, a) SET(1, bitfield_level, b) SET(2, bool, c) SET(3, int, d),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d))

/* The second member of bits_packed_wide is spread over nine bytes with GCC */
#pragma pack(push, 1)
typedef struct { signed char a; unsigned int b : 12; unsigned int c : 25; signed char d; } bits_packed;
typedef struct { unsigned char a : 4; unsigned long long b : 64; } bits_packed_wide;
#pragma pack(pop)
BITFIELD_TEST(bits_packed,
    SET(0, signed char, a) SET(1, unsigned int, b) SET(2, unsigned int, c) SET(3, signed char, d),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d))
BITFIELD_TEST(bits_packed_wide,
    SET(0, unsigned char, a) SET(1, unsigned long long, b),
    GET(0, a) GET(1, b))

#pragma pack(push, 2)
typedef struct { signed char a; unsigned int b : 12; unsigned int c : 25; signed char d; } bits_packed_two;
#pragma pack(pop)
BITFIELD_TEST(bits_packed_two,
    SET(0, signed char, a) SET(1, unsigned int, b) SET(2, unsigned int, c) SET(3, signed char, d),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d))

typedef union { unsigned int a; unsigned int b : 5; int c : 11; unsigned char d : 3; } bits_union;
BITFIELD_TEST(bits_union,
    SET(0, unsigned int, a) SET(1, unsigned int, b) SET(2, int, c) SET(3, unsigned char, d),
    GET(0, a) GET(1, b) GET(2, c) GET(3, d))

/* GCC on Windows does not use the rules of MSVC for unions */
typedef union { unsigned char a; unsigned int b : 7; int : 20; } bits_union_alignment;
BITFIELD_TEST(bits_union_alignment,
    SET(0, unsigned char, a) SET(1, unsigned int, b),
    GET(0, a) GET(1, b))

/* Structs by value */
bits_simple bitfield_return_simple(unsigned int a, int b, unsigned int c) {
    bits_simple s;
    memset(&s, 0, sizeof(s));
    s.a = a;
    s.b = b;
    s.c = c;
    return s;
}

long long bitfield_sum_simple(bits_simple s) {
    return (long long) s.a + s.b + s.c;
}

long long bitfield_sum_types(bits_types s) {
    return (long long) (s.a + s.b + s.c + s.d + s.e);
}

typedef struct { double a; unsigned int b : 5; unsigned int c : 12; } bits_double;

bits_double bitfield_return_double(double a, unsigned int b, unsigned int c) {
    bits_double s;
    memset(&s, 0, sizeof(s));
    s.a = a;
    s.b = b;
    s.c = c;
    return s;
}

double bitfield_sum_double(bits_double s) {
    return s.a + s.b + s.c;
}
