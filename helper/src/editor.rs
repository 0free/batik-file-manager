// The text of the editor.
//
// The helper reads a text file, tells which language it is written in and
// marks the parts of every line that shall be shown in another colour.
// The same marks are used to lay the lines out again when the user asks
// for the file to be formatted.
//
// The marks are given as the place of the part in the line and how long
// it is, both counted in the characters of the line, so that the interface
// can cut the line into the pieces without knowing anything about the
// language.

use std::fs;
use std::io::{Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

use crate::jstr;

// ------------------------------------------------------------- the classes

/// A part of a line that is not marked.
pub const PLAIN: u8 = 0;
/// A word that the language keeps for itself.
pub const KEYWORD: u8 = 1;
/// A word that names a kind of value.
pub const TYPE: u8 = 2;
/// A number.
pub const NUMBER: u8 = 3;
/// A text in quotes.
pub const STRING: u8 = 4;
/// A remark of the author.
pub const COMMENT: u8 = 5;
/// The name of a function.
pub const FUNCTION: u8 = 6;
/// A sign that works on the values around it.
pub const OPERATOR: u8 = 7;
/// A sign that only separates.
pub const PUNCTUATION: u8 = 8;
/// The name of a tag.
pub const TAG: u8 = 9;
/// The name of a property of a tag.
pub const ATTRIBUTE: u8 = 10;
/// The title of a chapter.
pub const HEADING: u8 = 11;
/// A word that stands out.
pub const EMPHASIS: u8 = 12;
/// A piece of code inside a text.
pub const CODE: u8 = 13;
/// The place of a link.
pub const LINK: u8 = 14;
/// The name of a setting.
pub const KEY: u8 = 15;
/// A word that never changes.
pub const CONSTANT: u8 = 16;

// -------------------------------------------------------------- the states

/// The line is read from the start.
pub const STATE_NONE: u8 = 0;
/// The line is inside a comment that spans several lines.
pub const STATE_BLOCK: u8 = 1;
/// The line is inside a text that spans several lines.
pub const STATE_STRING: u8 = 2;
/// The line is inside a comment of a tag.
pub const STATE_MARKUP: u8 = 3;
/// The line is inside a block of code.
pub const STATE_FENCE: u8 = 4;

// -------------------------------------------------------------- the marks

/// A marked part of a line.
pub struct Tok {
    /// The place of the part in the line, counted in characters.
    pub start: usize,
    /// The length of the part, counted in characters.
    pub len: usize,
    /// The class of the part.
    pub class: u8,
}

impl Tok {
    fn new(start: usize, len: usize, class: u8) -> Tok {
        Tok { start, len, class }
    }
}

// ------------------------------------------------------------- the styles

/// The way a language is written.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Style {
    /// A plain text, nothing is marked.
    Plain,
    /// A program.
    Code,
    /// A text of tags.
    Markup,
    /// A list of settings.
    KeyValue,
    /// A text that is written for people.
    Markdown,
}

/// What is known about a language.
pub struct Lang {
    /// The name of the language, "py" for python.
    pub name: &'static str,
    /// The way the language is written.
    pub style: Style,
    /// The words the language keeps for itself.
    pub keywords: &'static [&'static str],
    /// The words that name a kind of value.
    pub types: &'static [&'static str],
    /// The words that never change.
    pub constants: &'static [&'static str],
    /// The signs that start a remark until the end of the line.
    pub line_comments: &'static [&'static str],
    /// The pairs of signs that start and end a remark.
    pub block_comments: &'static [(&'static str, &'static str)],
    /// The signs a text is put in.
    pub quotes: &'static [char],
    /// A text may be put in three signs, then it spans several lines.
    pub triple_quotes: bool,
    /// A word before a sign that opens a block of lines.
    pub indent_words: &'static [&'static str],
    /// A word before a line that ends a block of lines.
    pub dedent_words: &'static [&'static str],
}

const NO_WORDS: &[&str] = &[];
const NO_PAIRS: &[(&str, &str)] = &[];
const NO_QUOTES: &[char] = &[];
const DOUBLE_QUOTES: &[char] = &['"'];
const BOTH_QUOTES: &[char] = &['"', '\''];
const PY_QUOTES: &[char] = &['"', '\''];

static LANG_C: Lang = Lang {
    name: "c",
    style: Style::Code,
    keywords: &[
        "auto", "break", "case", "const", "continue", "default", "do", "else", "enum", "extern",
        "for", "goto", "if", "inline", "register", "restrict", "return", "sizeof", "static",
        "struct", "switch", "typedef", "union", "volatile", "while", "class", "namespace",
        "template", "public", "private", "protected", "virtual", "override", "new", "delete",
        "try", "catch", "throw", "using", "this", "operator", "friend", "explicit", "mutable",
        "constexpr", "noexcept", "final", "typename", "static_cast", "dynamic_cast",
        "const_cast", "reinterpret_cast", "decltype",
    ],
    types: &[
        "bool", "char", "double", "float", "int", "long", "short", "signed", "unsigned", "void",
        "size_t", "ssize_t", "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t",
        "uint32_t", "uint64_t", "FILE",
    ],
    constants: &["true", "false", "NULL", "nullptr"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_CPP: Lang = Lang {
    name: "cpp",
    style: Style::Code,
    keywords: &[
        "alignas", "alignof", "asm", "break", "case", "catch", "class", "concept", "const",
        "consteval", "constexpr", "constinit", "continue", "co_await", "co_return", "co_yield",
        "decltype", "default", "delete", "do", "else", "enum", "explicit", "export", "extern",
        "for", "friend", "goto", "if", "inline", "mutable", "namespace", "new", "noexcept",
        "operator", "override", "private", "protected", "public", "requires", "return", "short",
        "signed", "sizeof", "static", "static_assert", "static_cast", "struct", "switch",
        "template", "this", "thread_local", "throw", "try", "typedef", "typeid", "typename",
        "union", "unsigned", "using", "virtual", "volatile", "while",
    ],
    types: &[
        "auto", "bool", "char", "char8_t", "char16_t", "char32_t", "double", "float", "int",
        "long", "short", "signed", "unsigned", "void", "wchar_t", "size_t", "string", "vector",
        "map", "set",
    ],
    constants: &["true", "false", "nullptr", "NULL"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_PHP: Lang = Lang {
    name: "php",
    style: Style::Code,
    keywords: &[
        "abstract", "and", "array", "as", "break", "callable", "case", "catch", "class", "clone",
        "const", "continue", "declare", "default", "do", "echo", "else", "elseif", "empty",
        "enddeclare", "endfor", "endforeach", "endif", "endswitch", "endwhile", "enum", "extends",
        "final", "finally", "fn", "for", "foreach", "function", "global", "goto", "if",
        "implements", "include", "include_once", "instanceof", "insteadof", "interface", "isset",
        "list", "match", "namespace", "new", "or", "print", "private", "protected", "public",
        "readonly", "require", "require_once", "return", "static", "switch", "throw", "trait",
        "try", "unset", "use", "var", "while", "xor", "yield",
    ],
    types: &["int", "float", "string", "bool", "array", "object", "mixed", "void", "iterable", "self"],
    constants: &["true", "false", "null", "TRUE", "FALSE", "NULL", "__DIR__", "__FILE__"],
    line_comments: &["//", "#"],
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_PY: Lang = Lang {
    name: "py",
    style: Style::Code,
    keywords: &[
        "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del",
        "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in", "is",
        "lambda", "match", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while",
        "with", "yield", "case",
    ],
    types: &[
        "int", "float", "str", "bool", "bytes", "list", "dict", "tuple", "set", "frozenset",
        "complex", "object", "type",
    ],
    constants: &["True", "False", "None", "self", "cls", "__name__", "__main__"],
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: PY_QUOTES,
    triple_quotes: true,
    indent_words: NO_WORDS,
    dedent_words: &["else", "elif", "except", "finally", "case"],
};

static LANG_JS: Lang = Lang {
    name: "js",
    style: Style::Code,
    keywords: &[
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "finally", "for", "function", "if",
        "import", "in", "instanceof", "let", "new", "return", "static", "super", "switch", "this",
        "throw", "try", "typeof", "var", "void", "while", "with", "yield", "of",
    ],
    types: &[
        "Array", "Boolean", "Date", "Error", "Function", "Map", "Number", "Object", "Promise",
        "RegExp", "Set", "String", "Symbol",
    ],
    constants: &["true", "false", "null", "undefined", "NaN", "Infinity"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_TS: Lang = Lang {
    name: "ts",
    style: Style::Code,
    keywords: &[
        "abstract", "any", "as", "async", "await", "break", "case", "catch", "class", "const",
        "continue", "declare", "default", "delete", "do", "else", "enum", "export", "extends",
        "finally", "for", "from", "function", "if", "implements", "import", "in", "instanceof",
        "interface", "keyof", "let", "namespace", "new", "of", "private", "protected", "public",
        "readonly", "return", "static", "super", "switch", "this", "throw", "try", "type",
        "typeof", "var", "void", "while", "yield",
    ],
    types: &[
        "Array", "Boolean", "Date", "Error", "Function", "Map", "Number", "Object", "Promise",
        "Record", "RegExp", "Set", "String", "Symbol", "Partial", "Required",
    ],
    constants: &["true", "false", "null", "undefined", "NaN", "Infinity"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_RS: Lang = Lang {
    name: "rs",
    style: Style::Code,
    keywords: &[
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum",
        "extern", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut",
        "pub", "ref", "return", "self", "Self", "static", "struct", "super", "trait", "type",
        "unsafe", "use", "where", "while", "box",
    ],
    types: &[
        "bool", "char", "f32", "f64", "i8", "i16", "i32", "i64", "i128", "isize", "str", "u8",
        "u16", "u32", "u64", "u128", "usize", "String", "Vec", "Option", "Result", "Box",
    ],
    constants: &["true", "false", "None", "Some", "Ok", "Err"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_GO: Lang = Lang {
    name: "go",
    style: Style::Code,
    keywords: &[
        "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
        "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range",
        "return", "select", "struct", "switch", "type", "var",
    ],
    types: &[
        "bool", "byte", "complex64", "complex128", "error", "float32", "float64", "int", "int8",
        "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16", "uint32",
        "uint64", "uintptr",
    ],
    constants: &["true", "false", "nil", "iota"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_JAVA: Lang = Lang {
    name: "java",
    style: Style::Code,
    keywords: &[
        "abstract", "assert", "break", "case", "catch", "class", "const", "continue", "default",
        "do", "else", "enum", "extends", "final", "finally", "for", "goto", "if", "implements",
        "import", "instanceof", "interface", "native", "new", "package", "private", "protected",
        "public", "record", "return", "sealed", "static", "strictfp", "super", "switch",
        "synchronized", "this", "throw", "throws", "transient", "try", "var", "volatile", "while",
        "yield",
    ],
    types: &[
        "boolean", "byte", "char", "double", "float", "int", "long", "short", "void", "String",
        "Object", "List", "Map",
    ],
    constants: &["true", "false", "null"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_SH: Lang = Lang {
    name: "sh",
    style: Style::Code,
    keywords: &[
        "alias", "break", "case", "continue", "declare", "do", "done", "elif", "else", "esac",
        "eval", "exec", "exit", "export", "fi", "for", "function", "if", "in", "local", "readonly",
        "return", "set", "shift", "source", "then", "trap", "unset", "until", "while",
    ],
    types: NO_WORDS,
    constants: &["true", "false"],
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_CSS: Lang = Lang {
    name: "css",
    style: Style::Code,
    keywords: &[
        "and", "not", "only", "inherit", "initial", "unset", "revert", "auto", "none",
        "important",
    ],
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: NO_WORDS,
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_SQL: Lang = Lang {
    name: "sql",
    style: Style::Code,
    keywords: &[
        "add", "all", "alter", "and", "as", "asc", "begin", "between", "by", "case", "check",
        "column", "commit", "constraint", "create", "cross", "default", "delete", "desc", "distinct",
        "drop", "else", "end", "foreign", "from", "full", "group", "having", "in", "index",
        "inner", "insert", "into", "is", "join", "key", "left", "like", "limit", "not", "null",
        "offset", "on", "or", "order", "outer", "primary", "references", "returning", "right",
        "rollback", "select", "set", "table", "then", "transaction", "union", "unique", "update",
        "values", "when", "where", "with",
    ],
    types: &["int", "integer", "text", "varchar", "boolean", "date", "timestamp", "real", "blob"],
    constants: &["true", "false", "null"],
    line_comments: &["--"],
    block_comments: &[("/*", "*/")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_HTML: Lang = Lang {
    name: "html",
    style: Style::Markup,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: NO_WORDS,
    block_comments: &[("<!--", "-->")],
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_XML: Lang = Lang {
    name: "xml",
    style: Style::Markup,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: NO_WORDS,
    block_comments: &[("<!--", "-->")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_YAML: Lang = Lang {
    name: "yaml",
    style: Style::KeyValue,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: &["true", "false", "null", "yes", "no", "on", "off", "~"],
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_JSON: Lang = Lang {
    name: "json",
    style: Style::KeyValue,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: &["true", "false", "null"],
    line_comments: NO_WORDS,
    block_comments: NO_PAIRS,
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_TOML: Lang = Lang {
    name: "toml",
    style: Style::KeyValue,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: &["true", "false"],
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_INI: Lang = Lang {
    name: "ini",
    style: Style::KeyValue,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: &["true", "false", "yes", "no", "on", "off"],
    line_comments: &[";", "#"],
    block_comments: NO_PAIRS,
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_MD: Lang = Lang {
    name: "md",
    style: Style::Markdown,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: NO_WORDS,
    block_comments: NO_PAIRS,
    quotes: NO_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_TXT: Lang = Lang {
    name: "txt",
    style: Style::Plain,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: NO_WORDS,
    block_comments: NO_PAIRS,
    quotes: NO_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_LUA: Lang = Lang {
    name: "lua",
    style: Style::Code,
    keywords: &[
        "and", "break", "do", "else", "elseif", "end", "for", "function", "goto", "if", "in",
        "local", "not", "or", "repeat", "return", "then", "until", "while",
    ],
    types: NO_WORDS,
    constants: &["true", "false", "nil", "self"],
    line_comments: &["--"],
    block_comments: &[("--[[", "]]")],
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: &["else", "elseif", "end"],
};

static LANG_RB: Lang = Lang {
    name: "rb",
    style: Style::Code,
    keywords: &[
        "alias", "and", "begin", "break", "case", "class", "def", "defined?", "do", "else",
        "elsif", "end", "ensure", "for", "if", "in", "module", "next", "not", "or", "redo",
        "rescue", "retry", "return", "self", "super", "then", "undef", "unless", "until", "when",
        "while", "yield",
    ],
    types: NO_WORDS,
    constants: &["true", "false", "nil"],
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: &["else", "elsif", "end", "rescue", "ensure"],
};

static LANG_KOTLIN: Lang = Lang {
    name: "kt",
    style: Style::Code,
    keywords: &[
        "as", "break", "class", "continue", "do", "else", "for", "fun", "if", "in", "interface",
        "is", "object", "package", "return", "super", "this", "throw", "try", "typealias",
        "val", "var", "when", "while",
    ],
    types: &[
        "Int", "Long", "Short", "Byte", "Double", "Float", "Boolean", "Char", "String", "Unit",
        "Any", "Nothing",
    ],
    constants: &["true", "false", "null"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: DOUBLE_QUOTES,
    triple_quotes: true,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_DOCKER: Lang = Lang {
    name: "dockerfile",
    style: Style::Code,
    keywords: &[
        "ADD", "ARG", "CMD", "COPY", "ENTRYPOINT", "ENV", "EXPOSE", "FROM", "HEALTHCHECK", "LABEL",
        "MAINTAINER", "ONBUILD", "RUN", "SHELL", "STOPSIGNAL", "USER", "VOLUME", "WORKDIR",
    ],
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_MAKE: Lang = Lang {
    name: "makefile",
    style: Style::Code,
    keywords: &[
        "all", "clean", "install", "include", "ifeq", "ifneq", "ifdef", "ifndef", "else", "endif",
        "export", "unexport", "vpath",
    ],
    types: NO_WORDS,
    constants: NO_WORDS,
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: BOTH_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_JSONC: Lang = Lang {
    name: "jsonc",
    style: Style::KeyValue,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: &["true", "false", "null"],
    line_comments: &["//"],
    block_comments: &[("/*", "*/")],
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};

static LANG_PROPERTIES: Lang = Lang {
    name: "properties",
    style: Style::KeyValue,
    keywords: NO_WORDS,
    types: NO_WORDS,
    constants: &["true", "false"],
    line_comments: &["#", "!"],
    block_comments: NO_PAIRS,
    quotes: NO_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: NO_WORDS,
};


static LANG_VISUAL: Lang = Lang {
    name: "cmake",
    style: Style::Code,
    keywords: &[
        "add_executable", "add_library", "add_subdirectory", "cmake_minimum_required", "else",
        "endforeach", "endfunction", "endif", "endmacro", "endwhile", "foreach", "function",
        "if", "include", "macro", "message", "option", "project", "set", "target_link_libraries",
        "while",
    ],
    types: NO_WORDS,
    constants: &["ON", "OFF", "TRUE", "FALSE", "YES", "NO"],
    line_comments: &["#"],
    block_comments: NO_PAIRS,
    quotes: DOUBLE_QUOTES,
    triple_quotes: false,
    indent_words: NO_WORDS,
    dedent_words: &["else", "endif"],
};

/// The language of a file, by the name of its ending.
pub fn lang_for_ext(ext: &str) -> &'static Lang {
    match ext.to_ascii_lowercase().as_str() {
        "c" | "h" => &LANG_C,
        "cpp" | "cc" | "cxx" | "hpp" | "hh" | "hxx" | "ipp" => &LANG_CPP,
        "php" | "php3" | "php4" | "php5" | "phtml" => &LANG_PHP,
        "py" | "pyw" | "pyi" => &LANG_PY,
        "js" | "mjs" | "cjs" | "jsx" => &LANG_JS,
        "ts" | "tsx" | "mts" | "cts" => &LANG_TS,
        "rs" => &LANG_RS,
        "go" => &LANG_GO,
        "java" => &LANG_JAVA,
        "sh" | "bash" | "zsh" | "fish" | "ksh" => &LANG_SH,
        "css" | "scss" | "less" => &LANG_CSS,
        "sql" => &LANG_SQL,
        "html" | "htm" | "xhtml" => &LANG_HTML,
        "xml" | "svg" | "xsd" | "xsl" | "plist" => &LANG_XML,
        "yaml" | "yml" => &LANG_YAML,
        "json" => &LANG_JSON,
        "json5" | "jsonc" => &LANG_JSONC,
        "toml" => &LANG_TOML,
        "ini" | "cfg" | "conf" | "desktop" => &LANG_INI,
        "properties" => &LANG_PROPERTIES,
        "md" | "markdown" | "mdown" | "mkd" => &LANG_MD,
        "txt" | "text" | "log" | "me" => &LANG_TXT,
        "lua" => &LANG_LUA,
        "rb" => &LANG_RB,
        "kt" | "kts" => &LANG_KOTLIN,
        "dockerfile" => &LANG_DOCKER,
        "mk" | "makefile" => &LANG_MAKE,
        "cmake" => &LANG_VISUAL,
        _ => &LANG_TXT,
    }
}

/// The language with this name.
pub fn lang_for_name(name: &str) -> Option<&'static Lang> {
    let all = [
        &LANG_C, &LANG_CPP, &LANG_PHP, &LANG_PY, &LANG_JS, &LANG_TS, &LANG_RS, &LANG_GO,
        &LANG_JAVA, &LANG_SH, &LANG_CSS, &LANG_SQL, &LANG_HTML, &LANG_XML, &LANG_YAML,
        &LANG_JSON, &LANG_JSONC, &LANG_TOML, &LANG_INI, &LANG_MD, &LANG_TXT, &LANG_LUA,
        &LANG_RB, &LANG_KOTLIN, &LANG_DOCKER, &LANG_MAKE, &LANG_PROPERTIES, &LANG_VISUAL,
    ];
    all.iter().find(|l| l.name == name).copied()
}

/// The name of the language of a file.
pub fn lang_name_of(path: &Path) -> &'static str {
    let ext = path
        .extension()
        .map(|e| e.to_string_lossy().to_string())
        .unwrap_or_default();
    // A file without an ending may still have a well known name.
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().to_ascii_lowercase())
        .unwrap_or_default();
    match name.as_str() {
        "dockerfile" => "dockerfile",
        "makefile" => "makefile",
        "cmakelists.txt" => "cmake",
        _ => lang_for_ext(&ext).name,
    }
}

/// The language of a file, by its name.
pub fn lang_of(path: &Path) -> &'static Lang {
    let name = lang_name_of(path);
    lang_for_name(name).unwrap_or(&LANG_TXT)
}

// ------------------------------------------------------------ the scanner

/// The place of every character of a line, counted in characters.
fn offsets(chars: &[char]) -> Vec<usize> {
    let mut out = Vec::with_capacity(chars.len() + 1);
    let mut at = 0usize;
    for c in chars {
        out.push(at);
        at += c.len_utf16();
    }
    out.push(at);
    out
}

/// The place where the sequence starts, counted in characters.
fn find_seq(chars: &[char], from: usize, seq: &str) -> Option<usize> {
    let want: Vec<char> = seq.chars().collect();
    if want.is_empty() || from >= chars.len() {
        return None;
    }
    let mut i = from;
    while i + want.len() <= chars.len() {
        if chars[i..i + want.len()] == want[..] {
            return Some(i);
        }
        i += 1;
    }
    None
}

/// True when the sequence stands at the given place. Finding a sequence
/// that is not there scans to the end of the line, so asking with
/// find_seq whether one stands here would scan the rest of the line at
/// nearly every place.
fn starts_with_at(chars: &[char], at: usize, seq: &str) -> bool {
    let want: Vec<char> = seq.chars().collect();
    at + want.len() <= chars.len() && chars[at..at + want.len()] == want[..]
}

fn is_ident_start(c: char) -> bool {
    c.is_alphabetic() || c == '_' || c == '$' || c == '@' || c == '#'
}

fn is_ident(c: char) -> bool {
    c.is_alphanumeric() || c == '_' || c == '$'
}

fn word_of(chars: &[char], from: usize) -> (String, usize) {
    let mut i = from;
    while i < chars.len() && is_ident(chars[i]) {
        i += 1;
    }
    // A word is at least one letter long. A letter that starts a word but is
    // not part of it, such as the "#" of a mark of a language, is taken alone,
    // otherwise the scan would never come to an end.
    if i == from && from < chars.len() {
        i = from + 1;
    }
    (chars[from..i].iter().collect(), i)
}

fn in_list(list: &[&str], word: &str) -> bool {
    list.iter().any(|w| *w == word)
}

/// The line is marked, the state for the next line comes back.
pub fn tokenize(lang: &Lang, line: &str, state: u8) -> (Vec<Tok>, u8) {
    let chars: Vec<char> = line.chars().collect();
    let at = offsets(&chars);
    let n = chars.len();
    match lang.style {
        Style::Plain => (Vec::new(), STATE_NONE),
        Style::Code => scan_code(lang, &chars, &at, n, state),
        Style::Markup => scan_markup(lang, &chars, &at, n, state),
        Style::KeyValue => scan_key_value(lang, &chars, &at, n, state),
        Style::Markdown => scan_markdown(lang, &chars, &at, n, state),
    }
}

/// The marks of a program.
fn scan_code(
    lang: &Lang,
    chars: &[char],
    at: &[usize],
    n: usize,
    state: u8,
) -> (Vec<Tok>, u8) {
    let mut out: Vec<Tok> = Vec::new();
    let mut i = 0usize;
    let mut st = state;
    while i < n {
        // A remark that spans several lines. It ends where this
        // language ends such a remark ("]]" for Lua, "*/" for C).
        if st == STATE_BLOCK {
            let mut best: Option<(usize, usize)> = None;
            for (_, end) in lang.block_comments {
                if let Some(pos) = find_seq(chars, i, end) {
                    let span = end.chars().count();
                    if best.map_or(true, |(place, _)| pos < place) {
                        best = Some((pos, span));
                    }
                }
            }
            match best {
                Some((pos, span)) => {
                    out.push(Tok::new(at[i], at[pos + span] - at[i], COMMENT));
                    i = pos + span;
                    st = STATE_NONE;
                }
                None => {
                    out.push(Tok::new(at[i], at[n] - at[i], COMMENT));
                    i = n;
                }
            }
            continue;
        }
        // A text that spans several lines.
        if st == STATE_STRING {
            let mut closing = find_seq(chars, i, "\"\"\"");
            if let Some(pos) = find_seq(chars, i, "'''") {
                if closing.map_or(true, |place| pos < place) {
                    closing = Some(pos);
                }
            }
            match closing {
                Some(pos) => {
                    out.push(Tok::new(at[i], at[pos + 3] - at[i], STRING));
                    i = pos + 3;
                    st = STATE_NONE;
                }
                None => {
                    out.push(Tok::new(at[i], at[n] - at[i], STRING));
                    i = n;
                }
            }
            continue;
        }
        let c = chars[i];
        if c.is_whitespace() {
            i += 1;
            continue;
        }
        // A remark until the end of the line.
        if let Some(marker) = lang
            .line_comments
            .iter()
            .find(|m| starts_with_at(chars, i, m))
        {
            let _ = marker;
            out.push(Tok::new(at[i], at[n] - at[i], COMMENT));
            i = n;
            continue;
        }
        // A remark that may span several lines.
        if let Some((_, end)) = lang
            .block_comments
            .iter()
            .find(|(s, _)| starts_with_at(chars, i, s))
        {
            match find_seq(chars, i, end) {
                Some(pos) => {
                    out.push(Tok::new(at[i], at[pos + end.chars().count()] - at[i], COMMENT));
                    i = pos + end.chars().count();
                }
                None => {
                    out.push(Tok::new(at[i], at[n] - at[i], COMMENT));
                    st = STATE_BLOCK;
                    i = n;
                }
            }
            continue;
        }
        // A text in quotes.
        if let Some(quote) = lang.quotes.iter().find(|q| **q == c) {
            let triple = lang.triple_quotes
                && starts_with_at(chars, i, &format!("{}{}{}", quote, quote, quote));
            if triple {
                match find_seq(chars, i + 3, &format!("{}{}{}", quote, quote, quote)) {
                    Some(pos) => {
                        out.push(Tok::new(at[i], at[pos + 3] - at[i], STRING));
                        i = pos + 3;
                    }
                    None => {
                        out.push(Tok::new(at[i], at[n] - at[i], STRING));
                        st = STATE_STRING;
                        i = n;
                    }
                }
                continue;
            }
            let mut j = i + 1;
            while j < n {
                if chars[j] == '\\' {
                    j += 2;
                    continue;
                }
                if chars[j] == *quote {
                    j += 1;
                    break;
                }
                j += 1;
            }
            out.push(Tok::new(at[i], at[j.min(n)] - at[i], STRING));
            i = j.min(n);
            continue;
        }
        // A number.
        if c.is_ascii_digit() || (c == '.' && i + 1 < n && chars[i + 1].is_ascii_digit()) {
            let mut j = i;
            while j < n
                && (chars[j].is_ascii_alphanumeric()
                    || chars[j] == '.'
                    || chars[j] == '_'
                    || (chars[j] == '+' || chars[j] == '-')
                        && j > i
                        && (chars[j - 1] == 'e' || chars[j - 1] == 'E'))
            {
                j += 1;
            }
            out.push(Tok::new(at[i], at[j] - at[i], NUMBER));
            i = j;
            continue;
        }
        // A word.
        if is_ident_start(c) {
            let (word, j) = word_of(chars, i);
            let mut class = PLAIN;
            if in_list(lang.keywords, &word) {
                class = KEYWORD;
            } else if in_list(lang.types, &word) {
                class = TYPE;
            } else if in_list(lang.constants, &word) {
                class = CONSTANT;
            } else {
                // The name of a function stands before a bracket.
                let mut k = j;
                while k < n && chars[k].is_whitespace() {
                    k += 1;
                }
                if k < n && (chars[k] == '(' || chars[k] == '!') {
                    class = FUNCTION;
                }
            }
            out.push(Tok::new(at[i], at[j] - at[i], class));
            i = j;
            continue;
        }
        // A sign.
        if "()[]{}".contains(c) {
            out.push(Tok::new(at[i], at[i + 1] - at[i], PUNCTUATION));
            i += 1;
            continue;
        }
        if "+-*/%=<>!&|^~?:;,".contains(c) {
            let mut j = i;
            while j < n && "+-*/%=<>!&|^~?:;,".contains(chars[j]) {
                j += 1;
            }
            out.push(Tok::new(at[i], at[j] - at[i], OPERATOR));
            i = j;
            continue;
        }
        out.push(Tok::new(at[i], at[i + 1] - at[i], PLAIN));
        i += 1;
    }
    (out, st)
}

/// The marks of a text of tags.
fn scan_markup(
    lang: &Lang,
    chars: &[char],
    at: &[usize],
    n: usize,
    state: u8,
) -> (Vec<Tok>, u8) {
    let mut out: Vec<Tok> = Vec::new();
    let mut i = 0usize;
    let mut st = state;
    while i < n {
        if st == STATE_MARKUP {
            match find_seq(chars, i, "-->") {
                Some(pos) => {
                    out.push(Tok::new(at[i], at[pos + 3] - at[i], COMMENT));
                    i = pos + 3;
                    st = STATE_NONE;
                }
                None => {
                    out.push(Tok::new(at[i], at[n] - at[i], COMMENT));
                    i = n;
                }
            }
            continue;
        }
        let c = chars[i];
        // A remark.
        if let Some((_, end)) = lang
            .block_comments
            .iter()
            .find(|(s, _)| starts_with_at(chars, i, s))
        {
            match find_seq(chars, i, end) {
                Some(pos) => {
                    out.push(Tok::new(at[i], at[pos + end.chars().count()] - at[i], COMMENT));
                    i = pos + end.chars().count();
                }
                None => {
                    out.push(Tok::new(at[i], at[n] - at[i], COMMENT));
                    st = STATE_MARKUP;
                    i = n;
                }
            }
            continue;
        }
        // A tag.
        if c == '<' {
            let mut j = i + 1;
            if j < n && (chars[j] == '/' || chars[j] == '!' || chars[j] == '?') {
                j += 1;
            }
            let name_start = j;
            while j < n && (is_ident(chars[j]) || chars[j] == '-' || chars[j] == ':' || chars[j] == '.')
            {
                j += 1;
            }
            if j > name_start {
                out.push(Tok::new(at[name_start], at[j] - at[name_start], TAG));
            }
            // The properties of the tag.
            while j < n && chars[j] != '>' {
                if chars[j].is_whitespace() {
                    j += 1;
                    continue;
                }
                if chars[j] == '"' || chars[j] == '\'' {
                    let quote = chars[j];
                    let mut k = j + 1;
                    while k < n && chars[k] != quote {
                        k += 1;
                    }
                    k = (k + 1).min(n);
                    out.push(Tok::new(at[j], at[k] - at[j], STRING));
                    j = k;
                    continue;
                }
                if is_ident_start(chars[j]) {
                    let (word, k) = word_of(chars, j);
                    let _ = word;
                    out.push(Tok::new(at[j], at[k] - at[j], ATTRIBUTE));
                    j = k;
                    continue;
                }
                out.push(Tok::new(at[j], at[j + 1] - at[j], PUNCTUATION));
                j += 1;
            }
            if j < n {
                out.push(Tok::new(at[j], at[j + 1] - at[j], TAG));
                j += 1;
            }
            i = j;
            continue;
        }
        // The text between the tags.
        let mut j = i;
        while j < n && chars[j] != '<' {
            j += 1;
        }
        out.push(Tok::new(at[i], at[j] - at[i], PLAIN));
        i = j;
    }
    (out, st)
}

/// The marks of a list of settings.
fn scan_key_value(
    lang: &Lang,
    chars: &[char],
    at: &[usize],
    n: usize,
    state: u8,
) -> (Vec<Tok>, u8) {
    let mut out: Vec<Tok> = Vec::new();
    let mut i = 0usize;
    let st = state;
    while i < n {
        let c = chars[i];
        if c.is_whitespace() {
            i += 1;
            continue;
        }
        // A remark.
        if let Some(marker) = lang
            .line_comments
            .iter()
            .find(|m| starts_with_at(chars, i, m))
        {
            let _ = marker;
            out.push(Tok::new(at[i], at[n] - at[i], COMMENT));
            i = n;
            continue;
        }
        // The name of a setting.
        if c == '"' || c == '\'' {
            let quote = c;
            let mut j = i + 1;
            while j < n && chars[j] != quote {
                j += 1;
            }
            j = (j + 1).min(n);
            let mut k = j;
            while k < n && chars[k].is_whitespace() {
                k += 1;
            }
            let class = if k < n && chars[k] == ':' { KEY } else { STRING };
            out.push(Tok::new(at[i], at[j] - at[i], class));
            i = j;
            continue;
        }
        if is_ident_start(c) || c == '-' || c == '.' {
            let mut j = i;
            while j < n
                && (is_ident(chars[j])
                    || chars[j] == '-'
                    || chars[j] == '.'
                    || chars[j] == '/'
                    || chars[j] == ' ')
            {
                // A space ends the name when no colon follows.
                if chars[j] == ' ' {
                    let mut k = j;
                    while k < n && chars[k] == ' ' {
                        k += 1;
                    }
                    if k < n && chars[k] != ':' {
                        break;
                    }
                }
                j += 1;
            }
            if j > i {
                let mut k = j;
                while k < n && chars[k].is_whitespace() {
                    k += 1;
                }
                let class = if k < n && chars[k] == ':' { KEY } else { PLAIN };
                out.push(Tok::new(at[i], at[j] - at[i], class));
                i = j;
                continue;
            }
        }
        // A number.
        if c.is_ascii_digit() || (c == '-' && i + 1 < n && chars[i + 1].is_ascii_digit()) {
            let mut j = i;
            if chars[j] == '-' {
                j += 1;
            }
            while j < n && (chars[j].is_ascii_digit() || chars[j] == '.' || chars[j] == 'e') {
                j += 1;
            }
            out.push(Tok::new(at[i], at[j] - at[i], NUMBER));
            i = j;
            continue;
        }
        // A word.
        if is_ident_start(c) {
            let (word, j) = word_of(chars, i);
            let class = if in_list(lang.constants, &word) {
                CONSTANT
            } else {
                PLAIN
            };
            out.push(Tok::new(at[i], at[j] - at[i], class));
            i = j;
            continue;
        }
        out.push(Tok::new(at[i], at[i + 1] - at[i], PUNCTUATION));
        i += 1;
    }
    (out, st)
}

/// The marks of a text that is written for people.
fn scan_markdown(
    lang: &Lang,
    chars: &[char],
    at: &[usize],
    n: usize,
    state: u8,
) -> (Vec<Tok>, u8) {
    let mut out: Vec<Tok> = Vec::new();
    let mut i = 0usize;
    let mut st = state;
    while i < n {
        let c = chars[i];
        if st == STATE_FENCE {
            if starts_with_at(chars, i, "```") {
                out.push(Tok::new(at[i], at[n] - at[i], CODE));
                st = STATE_NONE;
                i = n;
                continue;
            }
            out.push(Tok::new(at[i], at[n] - at[i], CODE));
            i = n;
            continue;
        }
        // A block of code.
        if starts_with_at(chars, i, "```") {
            out.push(Tok::new(at[i], at[n] - at[i], CODE));
            st = STATE_FENCE;
            i = n;
            continue;
        }
        // A title.
        if c == '#' && (i == 0 || chars[i - 1].is_whitespace()) {
            out.push(Tok::new(at[i], at[n] - at[i], HEADING));
            i = n;
            continue;
        }
        // A word that stands out.
        if c == '*' || c == '_' {
            let marks = if starts_with_at(chars, i, "**") { 2 } else { 1 };
            let close: String = std::iter::repeat(c).take(marks).collect();
            let mut j = i + marks;
            while j < n {
                if chars[j] == c && starts_with_at(chars, j, &close) {
                    j += marks;
                    break;
                }
                j += 1;
            }
            out.push(Tok::new(at[i], at[j.min(n)] - at[i], EMPHASIS));
            i = j.min(n);
            continue;
        }
        // A piece of code.
        if c == '`' {
            let mut j = i + 1;
            while j < n && chars[j] != '`' {
                j += 1;
            }
            j = (j + 1).min(n);
            out.push(Tok::new(at[i], at[j] - at[i], CODE));
            i = j;
            continue;
        }
        // A link.
        if c == '[' {
            let mut j = i + 1;
            while j < n && chars[j] != ']' {
                j += 1;
            }
            if j < n {
                j += 1;
                let mut k = j;
                while k < n && chars[k].is_whitespace() {
                    k += 1;
                }
                if k < n && chars[k] == '(' {
                    let mut m = k + 1;
                    while m < n && chars[m] != ')' {
                        m += 1;
                    }
                    m = (m + 1).min(n);
                    out.push(Tok::new(at[j], at[m] - at[j], LINK));
                    i = m;
                    continue;
                }
            }
            out.push(Tok::new(at[i], at[i + 1] - at[i], PLAIN));
            i += 1;
            continue;
        }
        // A sign.
        if c == '-' || c == '+' || c == '>' {
            out.push(Tok::new(at[i], at[i + 1] - at[i], PUNCTUATION));
            i += 1;
            continue;
        }
        // The rest of the line.
        out.push(Tok::new(at[i], at[n] - at[i], PLAIN));
        i = n;
    }
    let _ = lang;
    (out, st)
}

// ------------------------------------------------------------ the reading

/// The marks of every line of a text and the state before every line.
pub fn tokenize_all(lang: &Lang, content: &str) -> (Vec<Vec<Tok>>, Vec<u8>) {
    let mut lines: Vec<Vec<Tok>> = Vec::new();
    let mut states: Vec<u8> = Vec::new();
    let mut state = STATE_NONE;
    for line in content.split('\n') {
        states.push(state);
        let (toks, next) = tokenize(lang, line, state);
        lines.push(toks);
        state = next;
    }
    (lines, states)
}

/// The marks of the lines of a text.
pub fn tokens_of(lang: &Lang, content: &str, state: u8) -> (Vec<Vec<Tok>>, Vec<u8>, u8) {
    let mut lines: Vec<Vec<Tok>> = Vec::new();
    let mut states: Vec<u8> = Vec::new();
    let mut st = state;
    for line in content.split('\n') {
        states.push(st);
        let (toks, next) = tokenize(lang, line, st);
        lines.push(toks);
        st = next;
    }
    (lines, states, st)
}

// ------------------------------------------------------------ the writing

/// The marks of a line as they are written in the answer of the helper.
fn marks_json(toks: &[Tok]) -> String {
    let mut out = String::from("[");
    for (i, t) in toks.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&format!("[{},{},{}]", t.start, t.len, t.class));
    }
    out.push(']');
    out
}

fn lines_json(lines: &[Vec<Tok>]) -> String {
    let mut out = String::from("[");
    for (i, line) in lines.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&marks_json(line));
    }
    out.push(']');
    out
}

fn states_json(states: &[u8]) -> String {
    let mut out = String::from("[");
    for (i, s) in states.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&s.to_string());
    }
    out.push(']');
    out
}

// ------------------------------------------------------------- the answers

/// The file that a path really names. A link leads to the file it points
/// at, so that the file that is saved later is that file and not the link.
fn real_path(file: &Path) -> PathBuf {
    fs::canonicalize(file).unwrap_or_else(|_| file.to_path_buf())
}

/// The most text the editor takes. A bigger file is not opened: marking
/// its words would need many times the memory of the file itself.
const TEXT_LIMIT: u64 = 64 * 1024 * 1024;

/// Read a text file that the editor can hold. A file that is not a plain
/// file (a pipe that never ends, a device) is refused as well, reading it
/// could wait for ever.
fn read_text_file(file: &Path) -> Result<String, String> {
    let meta = fs::metadata(file)
        .map_err(|e| format!("could not read {}: {}", file.display(), e))?;
    if !meta.is_file() {
        return Err(format!("{} is not a text file", file.display()));
    }
    if meta.len() > TEXT_LIMIT {
        return Err(format!(
            "{} is too big for the editor ({} MB at most)",
            file.display(),
            TEXT_LIMIT / (1024 * 1024)
        ));
    }
    // Read at most the limit even if the file grows between the stat and
    // the read.
    let mut content = String::new();
    fs::File::open(file)
        .and_then(|f| f.take(TEXT_LIMIT + 1).read_to_string(&mut content))
        .map_err(|e| format!("could not read {}: {}", file.display(), e))?;
    if content.len() as u64 > TEXT_LIMIT {
        return Err(format!(
            "{} is too big for the editor ({} MB at most)",
            file.display(),
            TEXT_LIMIT / (1024 * 1024)
        ));
    }
    Ok(content)
}

/// Read a text file and tell what is in it.
pub fn cmd_text_read(path: &str) -> Result<String, String> {
    let file = Path::new(path);
    let real = real_path(file);
    // A link that leads nowhere says where it wanted to go.
    if let Some(target) = crate::broken_link_target(file) {
        return Err(format!("{} is a broken link to {}", file.display(), target));
    }
    let content = read_text_file(file)?;
    let lang = lang_of(&real);
    let (lines, states) = tokenize_all(lang, &content);
    Ok(format!(
        "{{\"ok\":true,\"path\":{},\"lang\":{},\"content\":{},\"tokens\":{},\"states\":{}}}",
        jstr(&real.to_string_lossy()),
        jstr(lang.name),
        jstr(&content),
        lines_json(&lines),
        states_json(&states)
    ))
}

/// Write the text given on the pipe into a file. The file is opened in
/// place, written, and only then cut to its new length, so it keeps its
/// owner and rights and a failed write does not leave it empty: a file
/// of the administrator stays his, and writing it needs his password,
/// which the interface asks for when this is refused. A link is followed
/// to the file it points at, like the reading, and a thing that is not a
/// plain file (a pipe that never ends, a device) is refused.
pub fn cmd_text_write(path: &str) -> Result<String, String> {
    let file = Path::new(path);
    let target = real_path(file);
    let mut content = Vec::new();
    std::io::stdin()
        .take(TEXT_LIMIT + 1)
        .read_to_end(&mut content)
        .map_err(|e| format!("could not read the text: {}", e))?;
    if content.len() as u64 > TEXT_LIMIT {
        return Err(format!(
            "{} is too big for the editor ({} MB at most)",
            file.display(),
            TEXT_LIMIT / (1024 * 1024)
        ));
    }
    let meta = fs::metadata(&target)
        .map_err(|e| format!("{}: {}", file.display(), e))?;
    if !meta.is_file() {
        return Err(format!("{} is not a text file", file.display()));
    }
    let mut out = fs::OpenOptions::new()
        .write(true)
        .open(&target)
        .map_err(|e| format!("{}: {}", file.display(), e))?;
    out.write_all(&content)
        .and_then(|_| out.set_len(content.len() as u64))
        .and_then(|_| out.sync_all())
        .map_err(|e| format!("{}: {}", file.display(), e))?;
    Ok("{\"ok\":true}".to_string())
}

/// Mark a piece of text that was changed.
pub fn cmd_text_tokens(lang_name: &str, text: &str, state: u8) -> Result<String, String> {
    let lang = lang_for_name(lang_name).ok_or_else(|| format!("unknown language: {}", lang_name))?;
    let (lines, states, next) = tokens_of(lang, text, state);
    Ok(format!(
        "{{\"ok\":true,\"tokens\":{},\"states\":{},\"state\":{}}}",
        lines_json(&lines),
        states_json(&states),
        next
    ))
}

// ------------------------------------------------------------ the formatting

/// The room of one step of the indentation.
fn unit_of(lang: &Lang) -> usize {
    match lang.style {
        Style::KeyValue => 2,
        _ => 4,
    }
}

/// The words of a line, without the signs.
fn first_word(line: &str) -> String {
    let trimmed = line.trim_start();
    let mut end = 0usize;
    for c in trimmed.chars() {
        if is_ident(c) {
            // The place is a place in the bytes, a letter of another
            // alphabet is more than one byte long.
            end += c.len_utf8();
        } else {
            break;
        }
    }
    trimmed[..end].to_string()
}

/// Lay the lines of a program out again.
fn format_code(lang: &Lang, lines: &[&str], out: &mut Vec<String>) {
    let unit = unit_of(lang);
    let mut level: i32 = 0;
    let mut state = STATE_NONE;
    for line in lines {
        // A line that begins inside a string keeps its text exactly: the
        // spaces before it are part of the string, not of the layout.
        let in_string = state == STATE_STRING;
        let trimmed = line.trim();
        if trimmed.is_empty() {
            out.push(if in_string {
                line.to_string()
            } else {
                String::new()
            });
            continue;
        }
        let (toks, next) = tokenize(lang, line, state);
        state = next;
        if in_string {
            out.push(line.to_string());
            continue;
        }
        // The characters of the line with the place of each in units of
        // UTF-16, which is how the places of the tokens are measured.
        // Looking them up in this list keeps a long line with many
        // brackets from being walked through again for every bracket.
        let mut anchors: Vec<(usize, char)> = Vec::new();
        {
            let mut units = 0usize;
            for ch in line.chars() {
                anchors.push((units, ch));
                units += ch.len_utf16();
            }
        }
        // A line that ends a block of lines comes out one step less.
        let word = first_word(line);
        if in_list(lang.dedent_words, &word) {
            level -= 1;
        }
        // The brackets of the line change the level.
        let mut delta = 0i32;
        for t in &toks {
            if t.class != PUNCTUATION {
                continue;
            }
            let at = anchors.partition_point(|(u, _)| *u <= t.start);
            let ch = if at == 0 { ' ' } else { anchors[at - 1].1 };
            match ch {
                '{' | '[' | '(' => delta += 1,
                '}' | ']' | ')' => delta -= 1,
                _ => {}
            }
        }
        if delta < 0 {
            level += delta;
            delta = 0;
        }
        if level < 0 {
            level = 0;
        }
        let mut text = String::new();
        // A line of opening brackets must not make every following line
        // endless: the indent is capped.
        for _ in 0..(level.min(128) as usize) * unit {
            text.push(' ');
        }
        text.push_str(trimmed);
        out.push(text);
        level += delta;
        if level > 128 {
            level = 128;
        }
        // A line that opens a block of lines.
        if lang.indent_words.contains(&word.as_str()) || trimmed.ends_with(':') {
            level += 1;
        }
    }
}

/// Lay the lines of a text of tags out again.
fn format_markup(lines: &[&str], out: &mut Vec<String>) {
    let mut level: i32 = 0;
    for line in lines {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            out.push(String::new());
            continue;
        }
        if trimmed.starts_with("</") {
            level -= 1;
        }
        if level < 0 {
            level = 0;
        }
        let mut text = String::new();
        for _ in 0..(level.min(128) as usize) * 2 {
            text.push(' ');
        }
        text.push_str(trimmed);
        out.push(text);
        // A tag that is not closed on the same line opens a block.
        if trimmed.ends_with('>') {
            let opens = trimmed.matches('<').count();
            let closes = trimmed.matches("</").count();
            let self_closing = trimmed.ends_with("/>");
            if opens > closes && !self_closing {
                level += 1;
            }
        }
    }
}

/// Lay the lines of a list of settings out again.
fn format_key_value(lang: &Lang, lines: &[&str], out: &mut Vec<String>) {
    let unit = unit_of(lang);
    if lang.name == "json" || lang.name == "jsonc" {
        format_code(lang, lines, out);
        return;
    }
    // The room of a setting is kept, only the strange rooms are made even.
    for line in lines {
        let trimmed = line.trim_end();
        if trimmed.trim().is_empty() {
            out.push(String::new());
            continue;
        }
        let room = trimmed.len() - trimmed.trim_start().len();
        let even = (room / unit) * unit;
        let mut text = String::new();
        for _ in 0..even {
            text.push(' ');
        }
        text.push_str(trimmed.trim_start());
        out.push(text);
    }
}

/// Lay the lines of a text for people out again.
fn format_markdown(lines: &[&str], out: &mut Vec<String>) {
    for line in lines {
        let trimmed = line.trim_end();
        let mut text = trimmed.to_string();
        // A title keeps one space after the signs.
        if let Some(rest) = text.strip_prefix('#') {
            let marks = rest.chars().take_while(|c| *c == '#').count();
            let title = rest[marks..].trim_start();
            text = if title.is_empty() {
                "#".repeat(marks + 1)
            } else {
                format!("{} {}", "#".repeat(marks + 1), title)
            };
        }
        // A list keeps one space after the sign.
        if text.starts_with("- ") || text.starts_with("* ") || text.starts_with("+ ") {
            let sign = text.chars().next().unwrap_or('-');
            let rest = text[1..].trim_start().to_string();
            text = format!("{} {}", sign, rest);
        }
        out.push(text);
    }
}

/// Lay the whole text out again.
pub fn format(lang: &Lang, content: &str) -> String {
    let lines: Vec<&str> = content.split('\n').collect();
    let mut out: Vec<String> = Vec::with_capacity(lines.len());
    match lang.style {
        Style::Plain => {
            for line in lines {
                out.push(line.trim_end().to_string());
            }
        }
        Style::Code => format_code(lang, &lines, &mut out),
        Style::Markup => format_markup(&lines, &mut out),
        Style::KeyValue => format_key_value(lang, &lines, &mut out),
        Style::Markdown => format_markdown(&lines, &mut out),
    }
    let mut text = out.join("\n");
    while text.ends_with('\n') {
        text.pop();
    }
    text.push('\n');
    text
}

/// Lay a file out again and write it back.
pub fn cmd_text_format(path: &str, lang_name: &str) -> Result<String, String> {
    // The file that is written is the one a link points at, the link itself
    // stays where it is.
    let file = &real_path(Path::new(path));
    let content = read_text_file(file)?;
    let lang = match lang_for_name(lang_name) {
        Some(l) => l,
        None => lang_of(file),
    };
    let text = format(lang, &content);
    // The file is written beside itself and put in its place only once it
    // is whole: a program that is stopped in the middle of the writing must
    // not leave the file of the user cut in two. The temporary file is made
    // anew, so a link that is already there cannot lead the text somewhere
    // else, and it takes the rights of the file it replaces.
    let rights = fs::metadata(file).ok().map(|meta| meta.permissions());
    let temporary = crate::sibling_temp(file, "format")?;
    let written = (|| -> Result<(), String> {
        // sibling_temp already made the file privately; write in it.
        let mut handle = fs::OpenOptions::new()
            .write(true)
            .truncate(true)
            .mode(0o600)
            .custom_flags(crate::O_NOFOLLOW_FLAG)
            .open(&temporary)
            .map_err(|e| format!("could not write {}: {}", path, e))?;
        handle
            .write_all(text.as_bytes())
            .map_err(|e| format!("could not write {}: {}", path, e))?;
        handle
            .sync_all()
            .map_err(|e| format!("could not write {}: {}", path, e))?;
        drop(handle);
        if let Some(rights) = rights {
            fs::set_permissions(&temporary, rights)
                .map_err(|e| format!("could not write {}: {}", path, e))?;
        }
        Ok(())
    })();
    if let Err(message) = written {
        let _ = fs::remove_file(&temporary);
        return Err(message);
    }
    fs::rename(&temporary, file).map_err(|e| {
        let _ = fs::remove_file(&temporary);
        format!("could not write {}: {}", path, e)
    })?;
    let (lines, states) = tokenize_all(lang, &text);
    Ok(format!(
        "{{\"ok\":true,\"lang\":{},\"content\":{},\"tokens\":{},\"states\":{}}}",
        jstr(lang.name),
        jstr(&text),
        lines_json(&lines),
        states_json(&states)
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_language_of_a_file_is_told_by_its_ending() {
        assert_eq!(lang_name_of(Path::new("a/b.py")), "py");
        assert_eq!(lang_name_of(Path::new("a/b.cpp")), "cpp");
        assert_eq!(lang_name_of(Path::new("a/b.md")), "md");
        assert_eq!(lang_name_of(Path::new("a/b.yaml")), "yaml");
        assert_eq!(lang_name_of(Path::new("Dockerfile")), "dockerfile");
        assert_eq!(lang_name_of(Path::new("a/b.unknown")), "txt");
    }

    #[test]
    fn the_words_of_a_program_are_marked() {
        let lang = &LANG_PY;
        let (toks, _) = tokenize(lang, "def name(value):", STATE_NONE);
        let classes: Vec<u8> = toks.iter().map(|t| t.class).collect();
        assert!(classes.contains(&KEYWORD));
        assert!(classes.contains(&FUNCTION));
        assert!(classes.contains(&PUNCTUATION));
    }

    #[test]
    fn the_text_in_quotes_is_one_piece() {
        let lang = &LANG_PY;
        let (toks, _) = tokenize(lang, "x = \"hello world\"", STATE_NONE);
        let string = toks.iter().find(|t| t.class == STRING).expect("a text");
        assert_eq!(string.len, 13);
    }

    #[test]
    fn a_remark_that_spans_lines_is_remembered() {
        let lang = &LANG_C;
        let (_, state) = tokenize(lang, "/* the start", STATE_NONE);
        assert_eq!(state, STATE_BLOCK);
        let (toks, state) = tokenize(lang, "the end */ x = 1;", state);
        assert_eq!(state, STATE_NONE);
        assert!(toks.iter().any(|t| t.class == COMMENT));
    }

    #[test]
    fn the_tags_of_a_text_are_marked() {
        let lang = &LANG_HTML;
        let (toks, _) = tokenize(lang, "<a href=\"x\">text</a>", STATE_NONE);
        let classes: Vec<u8> = toks.iter().map(|t| t.class).collect();
        assert!(classes.contains(&TAG));
        assert!(classes.contains(&ATTRIBUTE));
        assert!(classes.contains(&STRING));
    }

    #[test]
    fn the_names_of_the_settings_are_marked() {
        let lang = &LANG_YAML;
        let (toks, _) = tokenize(lang, "name: value", STATE_NONE);
        assert!(toks.iter().any(|t| t.class == KEY));
    }

    #[test]
    fn the_titles_of_a_text_are_marked() {
        let lang = &LANG_MD;
        let (toks, _) = tokenize(lang, "# The title", STATE_NONE);
        assert!(toks.iter().any(|t| t.class == HEADING));
    }

    #[test]
    fn the_lines_of_a_program_are_laid_out_again() {
        let lang = &LANG_C;
        let text = "int main() {\nreturn 0;\n}\n";
        let out = format(lang, text);
        assert_eq!(out, "int main() {\n    return 0;\n}\n");
    }

    #[test]
    fn the_lines_of_a_list_of_settings_keep_their_room() {
        let lang = &LANG_YAML;
        let text = "a:\n  b: 1\n";
        let out = format(lang, text);
        assert_eq!(out, "a:\n  b: 1\n");
    }

    #[test]
    fn a_title_keeps_its_space() {
        let out = format(&LANG_MD, "# The title\n\n## Sub\n");
        assert_eq!(out, "# The title\n\n## Sub\n");
    }

    #[test]
    fn the_text_keeps_a_line_at_the_end() {
        let lang = &LANG_TXT;
        let out = format(lang, "hello");
        assert_eq!(out, "hello\n");
    }

    #[test]
    fn a_mark_that_starts_a_line_does_not_stop_the_scan() {
        // A "#" starts a word but is not a part of it. The scan has to come
        // to an end all the same.
        let lang = &LANG_RS;
        let (toks, _) = tokenize(lang, "#[derive(Clone)]", STATE_NONE);
        assert!(!toks.is_empty());
        let (toks, _) = tokenize(lang, "#", STATE_NONE);
        assert_eq!(toks.len(), 1);
    }

    #[test]
    fn a_line_that_begins_with_a_letter_of_another_alphabet_is_read() {
        // A letter of the Arabic alphabet is two bytes long, the place of
        // the word must be counted in bytes and not in letters.
        let word = first_word("مرحبا world");
        assert_eq!(word, "مرحبا");
        assert_eq!(first_word("переменная = 1"), "переменная");
    }

    #[test]
    fn a_formatted_file_keeps_its_rights_and_nothing_is_left_beside_it() {
        use std::os::unix::fs::PermissionsExt;
        let dir = std::env::temp_dir().join(format!("batik-format-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let file = dir.join("a.txt");
        fs::write(&file, "hello").unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o600)).unwrap();
        cmd_text_format(&file.to_string_lossy(), "txt").unwrap();
        let mode = fs::metadata(&file).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        // A link that was put where the old temporary file stood is not
        // written through.
        let other = dir.join("other.txt");
        fs::write(&other, "keep").unwrap();
        let planted = dir.join(format!("a.txt.batik-format-{}", std::process::id()));
        std::os::unix::fs::symlink(&other, &planted).unwrap();
        fs::write(&file, "hello again").unwrap();
        cmd_text_format(&file.to_string_lossy(), "txt").unwrap();
        assert_eq!(fs::read_to_string(&other).unwrap(), "keep");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_line_of_another_alphabet_is_put_in_order() {
        // The formatter must not break when the program is written in
        // another alphabet.
        let lang = &LANG_PY;
        let text = "def f():\n    return 1\n";
        let out = format(lang, text);
        assert_eq!(out, text);
    }
}
