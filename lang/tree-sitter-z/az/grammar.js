// Assembly Z shares declarations, types and operand constraints with Native Z.
// The compiler checks the selected target, feature set and instruction encoding.
module.exports = grammar(require('../nz/grammar'), {
  name: 'az',

  rules: {
    source_file: $ => seq($.architecture, optional($.features), repeat1($.function_declaration)),

    architecture: _ => token(prec(2, /\/\/! arch: (x86_64|aarch64|riscv64)[ \t]*/)),
    features: _ => token(prec(2, /\/\/! features:[^\r\n]*/)),

    function_declaration: $ => seq(
      optional('pub'),
      optional(choice('export', 'inline', 'noinline')),
      $._function_prototype,
      field('body', $.asm_body),
    ),

    asm_body: $ => seq('{', repeat1(seq(optional('return'), $.asm_expression, ';')), '}'),

    asm_expression: $ => seq(
      'asm', optional('volatile'), '(',
      field('template', $.asm_template),
      optional($.asm_output), ')',
    ),

    asm_template: $ => choice(
      seq('"', optional($.instruction), repeat(seq($.asm_separator, optional($.instruction))), '"'),
      repeat1(seq('\\\\', optional($.instruction))),
    ),

    asm_separator: _ => choice('\\n', ';'),
    instruction: $ => seq(
      field('opcode', $.mnemonic),
      repeat(choice($._operand, seq('(', repeat($._operand), ')'))),
    ),

    _operand: $ => choice($.register, $.operand_reference, $.immediate, $.asm_symbol, $.asm_punctuation),
    mnemonic: _ => /[A-Za-z_.][A-Za-z0-9_.]*/,
    register: _ => token(prec(2, choice(
      /%%[A-Za-z][A-Za-z0-9]*/,
      /[xwsvqdhbf][0-9]+(\.[0-9]+[bhsd])?/,
      /[ast][0-9]+|f[ast][0-9]+|zero|ra|sp|gp|tp|fp|lr|xzr|wzr/,
    ))),
    operand_reference: _ => /%[A-Za-z]?\[[A-Za-z_][A-Za-z0-9_]*\]/,
    immediate: _ => /[#$]?[+-]?(0[xX][0-9A-Fa-f]+|[0-9]+[bf]?)/,
    asm_symbol: _ => /[A-Za-z_.$][A-Za-z0-9_.$]*/,
    asm_punctuation: _ => /[,+*\[\]{}!#%$=\-]/,
  },
});
