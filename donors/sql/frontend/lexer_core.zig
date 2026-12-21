//! Standalone lexer slice extracted from sqlite-zig/src/tokenize.zig.
//! It deliberately excludes sqlite3RunParser and its connection/parser callbacks.
const std = @import("std");
extern const sqlite3CtypeMap: [256]u8;
extern const sqlite3UpperToLower: [256]u8;

// ─── constants ──────────────────────────────────────────────────────────────
const SQLITE_OK: c_int = 0;
const SQLITE_ERROR: c_int = 1;
const SQLITE_INTERRUPT: c_int = 9;
const SQLITE_TOOBIG: c_int = 18;
const SQLITE_NOMEM: c_int = 7;
const SQLITE_DONE: c_int = 101;

const SQLITE_LIMIT_SQL_LENGTH: usize = 1;
const SQLITE_DIGIT_SEPARATOR: u8 = '_';
const SQLITE_Comments: u64 = 0x00040 << 32; // HI(0x00040)
const SQLITE_PREPARE_DONT_LOG: u32 = 0x10;
const PARSE_MODE_NORMAL: u8 = 0;
const PARSE_MODE_RENAME: u8 = 2;

// Token type codes (parse.h — identical in both configs).
const TK_SEMI: c_int = 1;
const TK_AS: c_int = 24;
const TK_LP: c_int = 22;
const TK_RP: c_int = 23;
const TK_ID: c_int = 60;
const TK_BITAND: c_int = 103;
const TK_BITOR: c_int = 104;
const TK_LSHIFT: c_int = 105;
const TK_RSHIFT: c_int = 106;
const TK_PLUS: c_int = 107;
const TK_MINUS: c_int = 108;
const TK_STAR: c_int = 109;
const TK_SLASH: c_int = 110;
const TK_REM: c_int = 111;
const TK_CONCAT: c_int = 112;
const TK_PTR: c_int = 113;
const TK_BITNOT: c_int = 115;
const TK_STRING: c_int = 118;
const TK_JOIN_KW: c_int = 119;
const TK_DOT: c_int = 142;
const TK_NE: c_int = 53;
const TK_EQ: c_int = 54;
const TK_GT: c_int = 55;
const TK_LE: c_int = 56;
const TK_LT: c_int = 57;
const TK_GE: c_int = 58;
const TK_COMMA: c_int = 25;
const TK_FLOAT: c_int = 154;
const TK_BLOB: c_int = 155;
const TK_INTEGER: c_int = 156;
const TK_VARIABLE: c_int = 157;
const TK_WINDOW: c_int = 165;
const TK_OVER: c_int = 166;
const TK_FILTER: c_int = 167;
const TK_QNUMBER: c_int = 183;
const TK_SPACE: c_int = 184;
const TK_COMMENT: c_int = 185;
const TK_ILLEGAL: c_int = 186;

// Character classes (CC_*) for the first byte of a token.
const CC_X: u8 = 0;
const CC_KYWD0: u8 = 1;
const CC_KYWD: u8 = 2;
const CC_DIGIT: u8 = 3;
const CC_DOLLAR: u8 = 4;
const CC_VARALPHA: u8 = 5;
const CC_VARNUM: u8 = 6;
const CC_SPACE: u8 = 7;
const CC_QUOTE: u8 = 8;
const CC_QUOTE2: u8 = 9;
const CC_PIPE: u8 = 10;
const CC_MINUS: u8 = 11;
const CC_LT: u8 = 12;
const CC_GT: u8 = 13;
const CC_EQ: u8 = 14;
const CC_BANG: u8 = 15;
const CC_SLASH: u8 = 16;
const CC_LP: u8 = 17;
const CC_RP: u8 = 18;
const CC_SEMI: u8 = 19;
const CC_PLUS: u8 = 20;
const CC_STAR: u8 = 21;
const CC_PERCENT: u8 = 22;
const CC_COMMA: u8 = 23;
const CC_AND: u8 = 24;
const CC_TILDA: u8 = 25;
const CC_DOT: u8 = 26;
const CC_ID: u8 = 27;
const CC_ILLEGAL: u8 = 28;
const CC_NUL: u8 = 29;
const CC_BOM: u8 = 30;

// SQLITE_ASCII character-class table (identical to aiClass[] in tokenize.c).
const aiClass = [256]u8{
    29, 28, 28, 28, 28, 28, 28, 28, 28, 7,  7,  28, 7,  7,  28, 28,
    28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
    7,  15, 8,  5,  4,  22, 24, 8,  17, 18, 21, 20, 23, 11, 26, 16,
    3,  3,  3,  3,  3,  3,  3,  3,  3,  3,  5,  19, 12, 14, 13, 6,
    5,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,
    1,  1,  1,  1,  1,  1,  1,  1,  0,  2,  2,  9,  28, 28, 28, 2,
    8,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,  1,
    1,  1,  1,  1,  1,  1,  1,  1,  0,  2,  2,  28, 10, 28, 25, 28,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 30,
    27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27, 27,
};

// ─── keyword hash table (reproduced from keywordhash.h) ──────────────────────
const zKWText = [666]u8{
    'R', 'E', 'I', 'N', 'D', 'E', 'X', 'E', 'D', 'E', 'S', 'C', 'A', 'P', 'E', 'A', 'C', 'H',
    'E', 'C', 'K', 'E', 'Y', 'B', 'E', 'F', 'O', 'R', 'E', 'I', 'G', 'N', 'O', 'R', 'E', 'G',
    'E', 'X', 'P', 'L', 'A', 'I', 'N', 'S', 'T', 'E', 'A', 'D', 'D', 'A', 'T', 'A', 'B', 'A',
    'S', 'E', 'L', 'E', 'C', 'T', 'A', 'B', 'L', 'E', 'F', 'T', 'H', 'E', 'N', 'D', 'E', 'F',
    'E', 'R', 'R', 'A', 'B', 'L', 'E', 'L', 'S', 'E', 'X', 'C', 'L', 'U', 'D', 'E', 'L', 'E',
    'T', 'E', 'M', 'P', 'O', 'R', 'A', 'R', 'Y', 'I', 'S', 'N', 'U', 'L', 'L', 'S', 'A', 'V',
    'E', 'P', 'O', 'I', 'N', 'T', 'E', 'R', 'S', 'E', 'C', 'T', 'I', 'E', 'S', 'N', 'O', 'T',
    'N', 'U', 'L', 'L', 'I', 'K', 'E', 'X', 'C', 'E', 'P', 'T', 'R', 'A', 'N', 'S', 'A', 'C',
    'T', 'I', 'O', 'N', 'A', 'T', 'U', 'R', 'A', 'L', 'T', 'E', 'R', 'A', 'I', 'S', 'E', 'X',
    'C', 'L', 'U', 'S', 'I', 'V', 'E', 'X', 'I', 'S', 'T', 'S', 'C', 'O', 'N', 'S', 'T', 'R',
    'A', 'I', 'N', 'T', 'O', 'F', 'F', 'S', 'E', 'T', 'R', 'I', 'G', 'G', 'E', 'R', 'A', 'N',
    'G', 'E', 'N', 'E', 'R', 'A', 'T', 'E', 'D', 'E', 'T', 'A', 'C', 'H', 'A', 'V', 'I', 'N',
    'G', 'L', 'O', 'B', 'E', 'G', 'I', 'N', 'N', 'E', 'R', 'E', 'F', 'E', 'R', 'E', 'N', 'C',
    'E', 'S', 'U', 'N', 'I', 'Q', 'U', 'E', 'R', 'Y', 'W', 'I', 'T', 'H', 'O', 'U', 'T', 'E',
    'R', 'E', 'L', 'E', 'A', 'S', 'E', 'A', 'T', 'T', 'A', 'C', 'H', 'B', 'E', 'T', 'W', 'E',
    'E', 'N', 'O', 'T', 'H', 'I', 'N', 'G', 'R', 'O', 'U', 'P', 'S', 'C', 'A', 'S', 'C', 'A',
    'D', 'E', 'F', 'A', 'U', 'L', 'T', 'C', 'A', 'S', 'E', 'C', 'O', 'L', 'L', 'A', 'T', 'E',
    'C', 'R', 'E', 'A', 'T', 'E', 'C', 'U', 'R', 'R', 'E', 'N', 'T', '_', 'D', 'A', 'T', 'E',
    'I', 'M', 'M', 'E', 'D', 'I', 'A', 'T', 'E', 'J', 'O', 'I', 'N', 'S', 'E', 'R', 'T', 'M',
    'A', 'T', 'C', 'H', 'P', 'L', 'A', 'N', 'A', 'L', 'Y', 'Z', 'E', 'P', 'R', 'A', 'G', 'M',
    'A', 'T', 'E', 'R', 'I', 'A', 'L', 'I', 'Z', 'E', 'D', 'E', 'F', 'E', 'R', 'R', 'E', 'D',
    'I', 'S', 'T', 'I', 'N', 'C', 'T', 'U', 'P', 'D', 'A', 'T', 'E', 'V', 'A', 'L', 'U', 'E',
    'S', 'V', 'I', 'R', 'T', 'U', 'A', 'L', 'W', 'A', 'Y', 'S', 'W', 'H', 'E', 'N', 'W', 'H',
    'E', 'R', 'E', 'C', 'U', 'R', 'S', 'I', 'V', 'E', 'A', 'B', 'O', 'R', 'T', 'A', 'F', 'T',
    'E', 'R', 'E', 'N', 'A', 'M', 'E', 'A', 'N', 'D', 'R', 'O', 'P', 'A', 'R', 'T', 'I', 'T',
    'I', 'O', 'N', 'A', 'U', 'T', 'O', 'I', 'N', 'C', 'R', 'E', 'M', 'E', 'N', 'T', 'C', 'A',
    'S', 'T', 'C', 'O', 'L', 'U', 'M', 'N', 'C', 'O', 'M', 'M', 'I', 'T', 'C', 'O', 'N', 'F',
    'L', 'I', 'C', 'T', 'C', 'R', 'O', 'S', 'S', 'C', 'U', 'R', 'R', 'E', 'N', 'T', '_', 'T',
    'I', 'M', 'E', 'S', 'T', 'A', 'M', 'P', 'R', 'E', 'C', 'E', 'D', 'I', 'N', 'G', 'F', 'A',
    'I', 'L', 'A', 'S', 'T', 'F', 'I', 'L', 'T', 'E', 'R', 'E', 'P', 'L', 'A', 'C', 'E', 'F',
    'I', 'R', 'S', 'T', 'F', 'O', 'L', 'L', 'O', 'W', 'I', 'N', 'G', 'F', 'R', 'O', 'M', 'F',
    'U', 'L', 'L', 'I', 'M', 'I', 'T', 'I', 'F', 'O', 'R', 'D', 'E', 'R', 'E', 'S', 'T', 'R',
    'I', 'C', 'T', 'O', 'T', 'H', 'E', 'R', 'S', 'O', 'V', 'E', 'R', 'E', 'T', 'U', 'R', 'N',
    'I', 'N', 'G', 'R', 'I', 'G', 'H', 'T', 'R', 'O', 'L', 'L', 'B', 'A', 'C', 'K', 'R', 'O',
    'W', 'S', 'U', 'N', 'B', 'O', 'U', 'N', 'D', 'E', 'D', 'U', 'N', 'I', 'O', 'N', 'U', 'S',
    'I', 'N', 'G', 'V', 'A', 'C', 'U', 'U', 'M', 'V', 'I', 'E', 'W', 'I', 'N', 'D', 'O', 'W',
    'B', 'Y', 'I', 'N', 'I', 'T', 'I', 'A', 'L', 'L', 'Y', 'P', 'R', 'I', 'M', 'A', 'R', 'Y',
};
const aKWHash = [127]u8{
    84,  92,  134, 82,  105, 29,  0,   0,   94,  0,   85,  72,  0,
    53,  35,  86,  15,  0,   42,  97,  54,  89,  135, 19,  0,   0,
    140, 0,   40,  129, 0,   22,  107, 0,   9,   0,   0,   123, 80,
    0,   78,  6,   0,   65,  103, 147, 0,   136, 115, 0,   0,   48,
    0,   90,  24,  0,   17,  0,   27,  70,  23,  26,  5,   60,  142,
    110, 122, 0,   73,  91,  71,  145, 61,  120, 74,  0,   49,  0,
    11,  41,  0,   113, 0,   0,   0,   109, 10,  111, 116, 125, 14,
    50,  124, 0,   100, 0,   18,  121, 144, 56,  130, 139, 88,  83,
    37,  30,  126, 0,   0,   108, 51,  131, 128, 0,   34,  0,   0,
    132, 0,   98,  38,  39,  0,   20,  45,  117, 93,
};
const aKWNext = [148]u8{
    0,   0,  0,   0,   0,   4,   0,   43,  0,  0,  106, 114, 0,   0,
    0,   2,  0,   0,   143, 0,   0,   0,   13, 0,  0,   0,   0,   141,
    0,   0,  119, 52,  0,   0,   137, 12,  0,  0,  62,  0,   138, 0,
    133, 0,  0,   36,  0,   0,   28,  77,  0,  0,  0,   0,   59,  0,
    47,  0,  0,   0,   0,   0,   0,   0,   0,  0,  0,   69,  0,   0,
    0,   0,  0,   146, 3,   0,   58,  0,   1,  75, 0,   0,   0,   31,
    0,   0,  0,   0,   0,   127, 0,   104, 0,  64, 66,  63,  0,   0,
    0,   0,  0,   46,  0,   16,  8,   0,   0,  0,  0,   0,   0,   0,
    0,   0,  0,   81,  101, 0,   112, 21,  7,  67, 0,   79,  96,  118,
    0,   0,  68,  0,   0,   99,  44,  0,   55, 0,  76,  0,   95,  32,
    33,  57, 25,  0,   102, 0,   0,   87,
};
const aKWLen = [148]u8{
    0,  7, 7,  5,  4, 6,  4, 5,  3,  6, 7,  3,  6, 6,
    7,  7, 3,  8,  2, 6,  5, 4,  4,  3, 10, 4,  7, 6,
    9,  4, 2,  6,  5, 9,  9, 4,  7,  3, 2,  4,  4, 6,
    11, 6, 2,  7,  5, 5,  9, 6,  10, 4, 6,  2,  3, 7,
    5,  9, 6,  6,  4, 5,  5, 10, 6,  5, 7,  4,  5, 7,
    6,  7, 7,  6,  5, 7,  3, 7,  4,  7, 6,  12, 9, 4,
    6,  5, 4,  7,  6, 12, 8, 8,  2,  6, 6,  7,  6, 4,
    5,  9, 5,  5,  6, 3,  4, 9,  13, 2, 2,  4,  6, 6,
    8,  5, 17, 12, 7, 9,  4, 4,  6,  7, 5,  9,  4, 4,
    5,  2, 5,  8,  6, 4,  9, 5,  8,  4, 3,  9,  5, 5,
    6,  4, 6,  2,  2, 9,  3, 7,
};
const aKWOffset = [148]u16{
    0,   0,   2,   2,   8,   9,   14,  16,  20,  23,  25,  25,  29,  33,
    36,  41,  46,  48,  53,  54,  59,  62,  65,  67,  69,  78,  81,  86,
    90,  90,  94,  99,  101, 105, 111, 119, 123, 123, 123, 126, 129, 132,
    137, 142, 146, 147, 152, 156, 160, 168, 174, 181, 184, 184, 187, 189,
    195, 198, 206, 211, 216, 219, 222, 226, 236, 239, 244, 244, 248, 252,
    259, 265, 271, 277, 277, 283, 284, 288, 295, 299, 306, 312, 324, 333,
    335, 341, 346, 348, 355, 359, 370, 377, 378, 385, 391, 397, 402, 408,
    412, 415, 424, 429, 433, 439, 441, 444, 453, 455, 457, 466, 470, 476,
    482, 490, 495, 495, 495, 511, 520, 523, 527, 532, 539, 544, 553, 557,
    560, 565, 567, 571, 579, 585, 588, 597, 602, 610, 610, 614, 623, 628,
    633, 639, 642, 645, 648, 650, 655, 659,
};
// aKWCode[i] — parser symbol code for the i-th keyword (TK_* values), copied
// 1:1 from keywordhash.h's aKWCode[] (148 entries, [0]=0 placeholder).
const aKWCode = [148]c_int{
    0, // 0 (unused)
    99, 117, 162, 39, 59, // REINDEX INDEXED INDEX DESC ESCAPE
    41, 125, 68, 33, 133, // EACH CHECK KEY BEFORE FOREIGN
    63, 64, 48, 2, 66, // FOR IGNORE LIKE_KW EXPLAIN INSTEAD
    164, 38, 24, 139, 16, // ADD DATABASE AS SELECT TABLE
    119, 160, 11, 132, 161, // JOIN_KW THEN END DEFERRABLE ELSE
    92, 129, 21, 21, 43, // EXCLUDE DELETE TEMP TEMP OR
    51, 83, 13, 138, 95, // ISNULL NULLS SAVEPOINT INTERSECT TIES
    52, 19, 67, 122, 48, // NOTNULL NOT NO NULL LIKE_KW
    137, 6, 28, 116, 119, // EXCEPT TRANSACTION ACTION ON JOIN_KW
    163, 72, 9, 20, 120, // ALTER RAISE EXCLUSIVE EXISTS CONSTRAINT
    152, 70, 69, 131, 78, // INTO OFFSET OF SET TRIGGER
    90, 96, 40, 148, 48, // RANGE GENERATED DETACH HAVING LIKE_KW
    5, 119, 126, 124, 3, // BEGIN JOIN_KW REFERENCES UNIQUE QUERY
    26, 82, 119, 14, 32, // WITHOUT WITH JOIN_KW RELEASE ATTACH
    49, 153, 93, 147, 35, // BETWEEN NOTHING GROUPS GROUP CASCADE
    31, 121, 158, 114, 17, // ASC DEFAULT CASE COLLATE CREATE
    101, 8, 144, 128, 47, // CTIME_KW IMMEDIATE JOIN INSERT MATCH
    4, 30, 71, 98, 7, // PLAN ANALYZE PRAGMA MATERIALIZED DEFERRED
    141, 45, 130, 140, 81, // DISTINCT IS UPDATE VALUES VIRTUAL
    97, 159, 150, 73, 27, // ALWAYS WHEN WHERE RECURSIVE ABORT
    29, 100, 44, 134, 88, // AFTER RENAME AND DROP PARTITION
    127, 15, 50, 36, 61, // AUTOINCR TO IN CAST COLUMNKW
    10, 37, 119, 101, 101, // COMMIT CONFLICT JOIN_KW CTIME_KW CTIME_KW
    86, 89, 42, 85, 167, // CURRENT PRECEDING FAIL LAST FILTER
    74, 84, 87, 143, 119, // REPLACE FIRST FOLLOWING FROM JOIN_KW
    149, 18, 146, 75, 94, // LIMIT IF ORDER RESTRICT OTHERS
    166, 151, 119, 12, 77, // OVER RETURNING JOIN_KW ROLLBACK ROWS
    76, 91, 135, 145, 79, // ROW UNBOUNDED UNION USING VACUUM
    80, 165, 62, 34, 65, // VIEW WINDOW DO BY INITIALLY
    136, 123, // ALL PRIMARY
};
const SQLITE_N_KEYWORD: c_int = 147;

inline fn charMap(x: u8) u8 {
    return sqlite3UpperToLower[x];
}

// IdChar(C): true if C is usable inside an identifier. SQLITE_ASCII form.
inline fn idChar(c: u8) bool {
    return (sqlite3CtypeMap[c] & 0x46) != 0;
}
inline fn isSpace(c: u8) bool {
    return (sqlite3CtypeMap[c] & 0x01) != 0;
}
inline fn isDigit(c: u8) bool {
    return (sqlite3CtypeMap[c] & 0x04) != 0;
}
inline fn isXdigit(c: u8) bool {
    return (sqlite3CtypeMap[c] & 0x08) != 0;
}

// keywordCode: if z[0..n-1] is a keyword, write its token code into *pType.
// Always returns n. Mirrors the static keywordCode() in keywordhash.h.
fn keywordCode(z: [*]const u8, n: i64, pType: *c_int) i64 {
    std.debug.assert(n >= 2);
    const un: u64 = @intCast(n);
    var i: i64 = @intCast(((@as(u64, charMap(z[0])) * 4) ^
        (@as(u64, charMap(z[@intCast(n - 1)])) * 3) ^ un) % 127);
    i = aKWHash[@intCast(i)];
    while (i > 0) : (i = aKWNext[@intCast(i)]) {
        const idx: usize = @intCast(i);
        if (aKWLen[idx] != un) continue;
        const zKW = zKWText[aKWOffset[idx]..];
        if ((z[0] & ~@as(u8, 0x20)) != zKW[0]) continue;
        if ((z[1] & ~@as(u8, 0x20)) != zKW[1]) continue;
        var j: usize = 2;
        while (j < un and (z[j] & ~@as(u8, 0x20)) == zKW[j]) j += 1;
        if (j < un) continue;
        pType.* = aKWCode[idx];
        break;
    }
    return n;
}

// ─── exported: sqlite3IsIdChar ───────────────────────────────────────────────
export fn sqlite3IsIdChar(c: u8) callconv(.c) c_int {
    return @intFromBool(idChar(c));
}

// ─── exported keyword API (from keywordhash.h) ───────────────────────────────
export fn sqlite3KeywordCode(z: [*]const u8, n: c_int) callconv(.c) c_int {
    var id: c_int = TK_ID;
    if (n >= 2) _ = keywordCode(z, n, &id);
    return id;
}
export fn sqlite3_keyword_name(i: c_int, pzName: *?[*]const u8, pnName: *c_int) callconv(.c) c_int {
    if (i < 0 or i >= SQLITE_N_KEYWORD) return SQLITE_ERROR;
    const idx: usize = @intCast(i + 1);
    pzName.* = zKWText[aKWOffset[idx]..].ptr;
    pnName.* = aKWLen[idx];
    return SQLITE_OK;
}
export fn sqlite3_keyword_count() callconv(.c) c_int {
    return SQLITE_N_KEYWORD;
}
export fn sqlite3_keyword_check(zName: [*]const u8, nName: c_int) callconv(.c) c_int {
    return @intFromBool(TK_ID != sqlite3KeywordCode(zName, nName));
}

// ─── exported: sqlite3GetToken ───────────────────────────────────────────────
export fn sqlite3GetToken(z: [*]const u8, tokenType: *c_int) callconv(.c) i64 {
    var i: i64 = undefined;
    var c: u8 = undefined;
    switch (aiClass[z[0]]) {
        CC_SPACE => {
            i = 1;
            while (isSpace(z[@intCast(i)])) i += 1;
            tokenType.* = TK_SPACE;
            return i;
        },
        CC_MINUS => {
            if (z[1] == '-') {
                i = 2;
                while (z[@intCast(i)] != 0 and z[@intCast(i)] != '\n') i += 1;
                tokenType.* = TK_COMMENT;
                return i;
            } else if (z[1] == '>') {
                tokenType.* = TK_PTR;
                return 2 + @as(i64, @intFromBool(z[2] == '>'));
            }
            tokenType.* = TK_MINUS;
            return 1;
        },
        CC_LP => {
            tokenType.* = TK_LP;
            return 1;
        },
        CC_RP => {
            tokenType.* = TK_RP;
            return 1;
        },
        CC_SEMI => {
            tokenType.* = TK_SEMI;
            return 1;
        },
        CC_PLUS => {
            tokenType.* = TK_PLUS;
            return 1;
        },
        CC_STAR => {
            tokenType.* = TK_STAR;
            return 1;
        },
        CC_SLASH => {
            if (z[1] != '*' or z[2] == 0) {
                tokenType.* = TK_SLASH;
                return 1;
            }
            i = 3;
            c = z[2];
            while ((c != '*' or z[@intCast(i)] != '/') and (blk: {
                c = z[@intCast(i)];
                break :blk c != 0;
            })) i += 1;
            if (c != 0) i += 1;
            tokenType.* = TK_COMMENT;
            return i;
        },
        CC_PERCENT => {
            tokenType.* = TK_REM;
            return 1;
        },
        CC_EQ => {
            tokenType.* = TK_EQ;
            return 1 + @as(i64, @intFromBool(z[1] == '='));
        },
        CC_LT => {
            c = z[1];
            if (c == '=') {
                tokenType.* = TK_LE;
                return 2;
            } else if (c == '>') {
                tokenType.* = TK_NE;
                return 2;
            } else if (c == '<') {
                tokenType.* = TK_LSHIFT;
                return 2;
            } else {
                tokenType.* = TK_LT;
                return 1;
            }
        },
        CC_GT => {
            c = z[1];
            if (c == '=') {
                tokenType.* = TK_GE;
                return 2;
            } else if (c == '>') {
                tokenType.* = TK_RSHIFT;
                return 2;
            } else {
                tokenType.* = TK_GT;
                return 1;
            }
        },
        CC_BANG => {
            if (z[1] != '=') {
                tokenType.* = TK_ILLEGAL;
                return 1;
            } else {
                tokenType.* = TK_NE;
                return 2;
            }
        },
        CC_PIPE => {
            if (z[1] != '|') {
                tokenType.* = TK_BITOR;
                return 1;
            } else {
                tokenType.* = TK_CONCAT;
                return 2;
            }
        },
        CC_COMMA => {
            tokenType.* = TK_COMMA;
            return 1;
        },
        CC_AND => {
            tokenType.* = TK_BITAND;
            return 1;
        },
        CC_TILDA => {
            tokenType.* = TK_BITNOT;
            return 1;
        },
        CC_QUOTE => {
            const delim = z[0];
            i = 1;
            c = 0;
            while (true) {
                c = z[@intCast(i)];
                if (c == 0) break;
                if (c == delim) {
                    if (z[@intCast(i + 1)] == delim) {
                        i += 1;
                    } else {
                        break;
                    }
                }
                i += 1;
            }
            if (c == '\'') {
                tokenType.* = TK_STRING;
                return i + 1;
            } else if (c != 0) {
                tokenType.* = TK_ID;
                return i + 1;
            } else {
                tokenType.* = TK_ILLEGAL;
                return i;
            }
        },
        CC_DOT => {
            if (!isDigit(z[1])) {
                tokenType.* = TK_DOT;
                return 1;
            }
            // Fall through into CC_DIGIT (floating point starting with '.').
            return scanNumber(z, tokenType);
        },
        CC_DIGIT => {
            return scanNumber(z, tokenType);
        },
        CC_QUOTE2 => {
            i = 1;
            c = z[0];
            while (c != ']' and (blk: {
                c = z[@intCast(i)];
                break :blk c != 0;
            })) i += 1;
            tokenType.* = if (c == ']') TK_ID else TK_ILLEGAL;
            return i;
        },
        CC_VARNUM => {
            tokenType.* = TK_VARIABLE;
            i = 1;
            while (isDigit(z[@intCast(i)])) i += 1;
            return i;
        },
        CC_DOLLAR, CC_VARALPHA => {
            var n: i64 = 0;
            tokenType.* = TK_VARIABLE;
            i = 1;
            while (true) {
                c = z[@intCast(i)];
                if (c == 0) break;
                if (idChar(c)) {
                    n += 1;
                } else if (c == '(' and n > 0) {
                    while (true) {
                        i += 1;
                        c = z[@intCast(i)];
                        if (c == 0 or isSpace(c) or c == ')') break;
                    }
                    if (c == ')') {
                        i += 1;
                    } else {
                        tokenType.* = TK_ILLEGAL;
                    }
                    break;
                } else if (c == ':' and z[@intCast(i + 1)] == ':') {
                    i += 1;
                } else {
                    break;
                }
                i += 1;
            }
            if (n == 0) tokenType.* = TK_ILLEGAL;
            return i;
        },
        CC_KYWD0 => {
            if (aiClass[z[1]] > CC_KYWD) {
                i = 1;
                return finishId(z, i, tokenType);
            }
            i = 2;
            while (aiClass[z[@intCast(i)]] <= CC_KYWD) i += 1;
            if (idChar(z[@intCast(i)])) {
                // Not a keyword after all — an identifier.
                i += 1;
                return finishId(z, i, tokenType);
            }
            tokenType.* = TK_ID;
            return keywordCode(z, i, tokenType);
        },
        CC_X => {
            if (z[1] == '\'') {
                tokenType.* = TK_BLOB;
                i = 2;
                while (isXdigit(z[@intCast(i)])) i += 1;
                if (z[@intCast(i)] != '\'' or @mod(i, 2) != 0) {
                    tokenType.* = TK_ILLEGAL;
                    while (z[@intCast(i)] != 0 and z[@intCast(i)] != '\'') i += 1;
                }
                if (z[@intCast(i)] != 0) i += 1;
                return i;
            }
            // Not a BLOB literal → an ID (no keyword starts with 'x').
            i = 1;
            return finishId(z, i, tokenType);
        },
        CC_KYWD, CC_ID => {
            i = 1;
            return finishId(z, i, tokenType);
        },
        CC_BOM => {
            if (z[1] == 0xbb and z[2] == 0xbf) {
                tokenType.* = TK_SPACE;
                return 3;
            }
            i = 1;
            return finishId(z, i, tokenType);
        },
        CC_NUL => {
            tokenType.* = TK_ILLEGAL;
            return 0;
        },
        else => {
            tokenType.* = TK_ILLEGAL;
            return 1;
        },
    }
}

// Tail shared by the CC_KYWD0/CC_X/CC_KYWD/CC_ID/CC_BOM "break" paths in C:
//   while( IdChar(z[i]) ){ i++; }  *tokenType = TK_ID;  return i;
fn finishId(z: [*]const u8, iStart: i64, tokenType: *c_int) i64 {
    var i = iStart;
    while (idChar(z[@intCast(i)])) i += 1;
    tokenType.* = TK_ID;
    return i;
}

// The CC_DIGIT case (also entered by CC_DOT fall-through for ".<digit>").
fn scanNumber(z: [*]const u8, tokenType: *c_int) i64 {
    var i: i64 = undefined;
    tokenType.* = TK_INTEGER;
    if (z[0] == '0' and (z[1] == 'x' or z[1] == 'X') and isXdigit(z[2])) {
        i = 3;
        while (true) : (i += 1) {
            if (!isXdigit(z[@intCast(i)])) {
                if (z[@intCast(i)] == SQLITE_DIGIT_SEPARATOR) {
                    tokenType.* = TK_QNUMBER;
                } else {
                    break;
                }
            }
        }
    } else {
        i = 0;
        while (true) : (i += 1) {
            if (!isDigit(z[@intCast(i)])) {
                if (z[@intCast(i)] == SQLITE_DIGIT_SEPARATOR) {
                    tokenType.* = TK_QNUMBER;
                } else {
                    break;
                }
            }
        }
        if (z[@intCast(i)] == '.') {
            if (tokenType.* == TK_INTEGER) tokenType.* = TK_FLOAT;
            i += 1;
            while (true) : (i += 1) {
                if (!isDigit(z[@intCast(i)])) {
                    if (z[@intCast(i)] == SQLITE_DIGIT_SEPARATOR) {
                        tokenType.* = TK_QNUMBER;
                    } else {
                        break;
                    }
                }
            }
        }
        if ((z[@intCast(i)] == 'e' or z[@intCast(i)] == 'E') and
            (isDigit(z[@intCast(i + 1)]) or
                ((z[@intCast(i + 1)] == '+' or z[@intCast(i + 1)] == '-') and isDigit(z[@intCast(i + 2)]))))
        {
            if (tokenType.* == TK_INTEGER) tokenType.* = TK_FLOAT;
            i += 2;
            while (true) : (i += 1) {
                if (!isDigit(z[@intCast(i)])) {
                    if (z[@intCast(i)] == SQLITE_DIGIT_SEPARATOR) {
                        tokenType.* = TK_QNUMBER;
                    } else {
                        break;
                    }
                }
            }
        }
    }
    while (idChar(z[@intCast(i)])) {
        tokenType.* = TK_ILLEGAL;
        i += 1;
    }
    return i;
}
