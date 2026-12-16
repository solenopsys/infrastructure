pub const lexer = @import("lexer.zig");
pub const ast = @import("ast.zig");
pub const parser = @import("parser.zig");
pub const dump = @import("dump.zig");

pub const Token = lexer.Token;
pub const TokenIndex = lexer.TokenIndex;
pub const Lexer = lexer.Lexer;
pub const Ast = ast.Ast;
pub const Node = ast.Node;
pub const NodeIndex = ast.NodeIndex;
pub const Diagnostic = ast.Diagnostic;
pub const ParseOptions = parser.ParseOptions;
pub const parse = parser.parse;
pub const parseWithOptions = parser.parseWithOptions;
pub const dumpAlloc = dump.dumpAlloc;

test {
    _ = lexer;
    _ = ast;
    _ = parser;
    _ = dump;
    _ = @import("samples_test.zig");
}
