/// <reference types="tree-sitter-cli/dsl" />
// @ts-check

/**
 * Shared Tree-sitter grammar factory for the Z language family:
 *   - sz: Script Z (zRun scripting, build.sz, services)
 *   - xz: UI Script Z (sz + JSX elements for Converged Native / Web)
 *   - cz: Contract Z (strict deterministic smart-contract subset for Fujin)
 *
 * Native Z (.nz) currently keeps its own Zig-compatible grammar in ../nz/grammar.js.
 */

const PREC = {
  ASSIGN: 1,
  ORELSE: 2,
  CATCH: 2,
  OR: 3,
  AND: 4,
  EQUALITY: 5,
  COMPARE: 6,
  BIT_OR: 7,
  BIT_XOR: 8,
  BIT_AND: 9,
  SHIFT: 10,
  ADD: 11,
  MUL: 12,
  UNARY: 13,
  STRUCT: 14,
  POSTFIX: 15,
};

function commaSep1(rule) {
  return seq(rule, repeat(seq(",", rule)));
}

/**
 * @param {{ name: string, dialect: "sz" | "xz" | "cz" }} opts
 */
module.exports = function defineZGrammar(opts) {
  const isScript = opts.dialect === "sz" || opts.dialect === "xz";
  const isJsx = opts.dialect === "xz";
  const isContract = opts.dialect === "cz";

  return grammar({
    name: opts.name,

    extras: ($) => [/[ \t\r\n]/, $.comment],

    word: ($) => $.identifier,

    conflicts: ($) => [
      ...(isScript ? [[$.block, $.object_literal]] : []),
      ...(isScript ? [[$._primary_expression, $.shorthand_property]] : []),
    ],

    rules: {
      source_file: ($) =>
        repeat(
          isScript
            ? choice($._declaration, $._statement)
            : $._declaration,
        ),

      comment: (_) => token(seq("//", /[^\n]*/)),

      // --- Top-level declarations ---

      _declaration: ($) =>
        choice(
          $.import_declaration,
          $.type_declaration,
          $.enum_declaration,
          $.union_declaration,
          $.error_declaration,
          $.function_declaration,
          ...(isContract ? [$.const_declaration] : [$.pub_variable_declaration]),
        ),

      // --- Imports ---

      import_declaration: ($) =>
        seq(
          "import",
          choice(
            seq(
              "{",
              optional(seq(commaSep1($.import_specifier), optional(","))),
              "}",
              "from",
              field("source", $.string_literal),
            ),
            seq(
              field("default", $.identifier),
              "from",
              field("source", $.string_literal),
            ),
            ...(isScript ? [field("source", $.string_literal)] : []),
          ),
          optional(";"),
        ),

      import_specifier: ($) =>
        seq(
          field("name", $.identifier),
          optional(seq("as", field("alias", $.identifier))),
        ),

      // --- Type / Enum / Union / Error declarations ---

      type_declaration: ($) =>
        seq(
          optional("pub"),
          "type",
          field("name", $._type_identifier),
          ...(isScript ? [optional($.type_parameters)] : []),
          choice(
            seq(
              "{",
              repeat(seq($.type_field, optional(choice(",", ";")))),
              "}",
            ),
            seq("=", field("value", $._type), optional(";")),
          ),
        ),

      type_parameters: ($) =>
        seq("<", commaSep1($._type_identifier), optional(","), ">"),

      type_field: ($) =>
        seq(
          field("name", $._field_identifier),
          ":",
          field("type", $._type),
        ),

      enum_declaration: ($) =>
        seq(
          optional("pub"),
          "enum",
          field("name", $._type_identifier),
          "{",
          repeat(seq($.enum_variant, optional(choice(",", ";")))),
          "}",
        ),

      enum_variant: ($) =>
        seq(
          field("name", $.identifier),
          optional(seq("=", field("value", $.integer_literal))),
        ),

      union_declaration: ($) =>
        seq(
          optional("pub"),
          "union",
          field("name", $._type_identifier),
          "{",
          repeat(seq($.union_variant, optional(choice(",", ";")))),
          "}",
        ),

      union_variant: ($) =>
        seq(
          field("name", $.identifier),
          optional(
            choice(
              seq(":", field("type", $._type)),
              seq(
                "{",
                repeat(seq($.type_field, optional(choice(",", ";")))),
                "}",
              ),
            ),
          ),
        ),

      error_declaration: ($) =>
        seq(
          optional("pub"),
          "error",
          field("name", $._type_identifier),
          "{",
          repeat(seq(field("variant", $.identifier), optional(choice(",", ";")))),
          "}",
        ),

      // --- Types ---

      _type: ($) =>
        choice(
          $.optional_type,
          $.array_type,
          ...(isScript ? [$.slice_type] : []),
          $.error_union_type,
          $._primary_type,
        ),

      _primary_type: ($) =>
        choice(
          $.primitive_type,
          ...(isContract ? [$.bounded_string_type] : []),
          ...(isScript ? [$.generic_type, $.function_type] : []),
          $._type_identifier,
        ),

      primitive_type: (_) =>
        choice(
          "u8",
          "u16",
          "u32",
          "u64",
          "u128",
          "i8",
          "i16",
          "i32",
          "i64",
          "i128",
          "bool",
          "void",
          "Address",
          ...(isScript ? ["f32", "f64", "string", "any"] : []),
        ),

      bounded_string_type: ($) =>
        prec(
          2,
          seq(
            "string",
            "[",
            field("capacity", $.integer_literal),
            "]",
          ),
        ),

      generic_type: ($) =>
        prec(
          1,
          seq(
            field("name", $._type_identifier),
            field("arguments", $.type_arguments),
          ),
        ),

      type_arguments: ($) =>
        seq("<", commaSep1($._type), optional(","), ">"),

      function_type: ($) =>
        prec.right(
          seq(
            "fn",
            "(",
            optional(seq(commaSep1($._type), optional(","))),
            ")",
            optional(field("return_type", $._type)),
          ),
        ),

      optional_type: ($) => prec.left(3, seq(field("inner", $._type), "?")),

      array_type: ($) =>
        prec.left(
          3,
          seq(
            field("element", $._type),
            "[",
            field("length", $.integer_literal),
            "]",
          ),
        ),

      slice_type: ($) =>
        prec.left(
          3,
          seq(field("element", $._type), "[", "]"),
        ),

      error_union_type: ($) =>
        prec.right(
          2,
          seq(
            optional(field("error", $._type)),
            "!",
            field("ok", $._type),
          ),
        ),

      // --- Functions ---

      function_declaration: ($) =>
        seq(
          optional("pub"),
          ...(isScript ? [optional("async")] : []),
          "fn",
          field("name", $.identifier),
          field("parameters", $.parameter_list),
          optional(field("return_type", $._type)),
          field("body", $.block),
        ),

      parameter_list: ($) =>
        seq(
          "(",
          optional(seq(commaSep1($.parameter), optional(","))),
          ")",
        ),

      parameter: ($) =>
        isScript
          ? seq(
              field("name", $.identifier),
              optional(seq(":", field("type", $._type))),
              optional(seq("=", field("default", $._expression))),
            )
          : seq(
              field("name", $.identifier),
              ":",
              field("type", $._type),
            ),

      // --- Statements ---

      block: ($) => seq("{", repeat($._statement), "}"),

      _statement: ($) =>
        choice(
          $.variable_declaration,
          $.if_statement,
          $.for_statement,
          ...(isScript ? [$.while_statement, $.throw_statement, $.try_catch_statement] : []),
          $.return_statement,
          $.break_statement,
          $.continue_statement,
          $.assignment_statement,
          $.expression_statement,
        ),

      pub_variable_declaration: ($) =>
        seq("pub", $.variable_declaration),

      const_declaration: ($) =>
        seq(
          optional("pub"),
          "const",
          field("name", $.identifier),
          optional(seq(":", field("type", $._type))),
          "=",
          field("value", $._expression),
          optional(";"),
        ),

      variable_declaration: ($) =>
        seq(
          field("kind", choice("const", "var")),
          field(
            "name",
            isScript
              ? choice($.identifier, $.object_pattern, $.array_pattern)
              : $.identifier,
          ),
          optional(seq(":", field("type", $._type))),
          "=",
          field("value", $._expression),
          optional(";"),
        ),

      object_pattern: ($) =>
        seq(
          "{",
          optional(seq(commaSep1($.object_pattern_field), optional(","))),
          "}",
        ),

      object_pattern_field: ($) =>
        seq(
          field("key", $.identifier),
          optional(seq(":", field("alias", $.identifier))),
        ),

      array_pattern: ($) =>
        seq(
          "[",
          optional(seq(commaSep1($.identifier), optional(","))),
          "]",
        ),

      if_statement: ($) =>
        seq(
          "if",
          "(",
          field("condition", $._expression),
          ")",
          field("consequence", $.block),
          optional(
            seq(
              "else",
              field("alternative", choice($.if_statement, $.block)),
            ),
          ),
        ),

      for_statement: ($) =>
        seq(
          "for",
          "(",
          choice(
            seq(
              field("iterator", $.identifier),
              "in",
              field("start", $._expression),
              "..",
              field("end", $._expression),
            ),
            seq(
              field("item", $.identifier),
              optional(seq(",", field("index", $.identifier))),
              "in",
              field("iterable", $._expression),
            ),
          ),
          ")",
          field("body", $.block),
        ),

      while_statement: ($) =>
        seq(
          "while",
          "(",
          field("condition", $._expression),
          ")",
          field("body", $.block),
        ),

      throw_statement: ($) =>
        prec.right(seq("throw", field("value", $._expression), optional(";"))),

      try_catch_statement: ($) =>
        seq(
          "try",
          field("body", $.block),
          choice(
            seq(
              "catch",
              optional(seq("|", field("error", $.identifier), "|")),
              field("handler", $.block),
              optional(seq("finally", field("finalizer", $.block))),
            ),
            seq("finally", field("finalizer", $.block)),
          ),
        ),

      return_statement: ($) =>
        prec.right(
          seq("return", optional(field("value", $._expression)), optional(";")),
        ),

      break_statement: (_) => seq("break", optional(";")),
      continue_statement: (_) => seq("continue", optional(";")),

      assignment_statement: ($) =>
        prec.right(
          PREC.ASSIGN,
          seq(
            field(
              "left",
              choice($.identifier, $.field_expression, $.index_expression),
            ),
            field(
              "operator",
              choice(
                "=",
                "+=",
                "-=",
                "*=",
                "/=",
                "%=",
                "&=",
                "|=",
                "^=",
                "<<=",
                ">>=",
              ),
            ),
            field("right", $._expression),
            optional(";"),
          ),
        ),

      expression_statement: ($) => seq($._expression, optional(";")),

      // --- Expressions ---

      _expression: ($) =>
        choice(
          $._primary_expression,
          $.if_expression,
          $.match_expression,
          ...(isScript ? [$.function_expression, $.new_expression] : []),
          $.try_expression,
          ...(isScript ? [$.await_expression] : []),
          $.catch_expression,
          $.orelse_expression,
          $.unary_expression,
          $.binary_expression,
          $.field_expression,
          ...(isScript ? [$.optional_field_expression] : []),
          $.index_expression,
          $.call_expression,
          $.cast_expression,
          $.struct_literal,
          ...(isJsx
            ? [
                $.jsx_element,
                $.jsx_self_closing_element,
                $.jsx_fragment,
              ]
            : []),
        ),

      _primary_expression: ($) =>
        choice(
          $.integer_literal,
          ...(isScript ? [$.float_literal] : []),
          $.boolean_literal,
          $.string_literal,
          ...(isScript ? [$.template_string] : []),
          $.null_literal,
          ...(isScript ? [$.undefined_literal] : []),
          $.error_value,
          $.enum_literal,
          $.identifier,
          $.parenthesized_expression,
          $.array_literal,
          ...(isScript ? [$.object_literal] : []),
        ),

      parenthesized_expression: ($) => seq("(", $._expression, ")"),

      error_value: ($) =>
        prec(PREC.POSTFIX, seq("error", ".", field("name", $.identifier))),

      enum_literal: ($) =>
        prec(PREC.POSTFIX, seq(".", field("name", $.identifier))),

      array_literal: ($) =>
        seq(
          "[",
          optional(
            seq(
              commaSep1(
                isScript ? choice($._expression, $.spread_element) : $._expression,
              ),
              optional(","),
            ),
          ),
          "]",
        ),

      spread_element: ($) => seq("...", $._expression),

      object_literal: ($) =>
        seq(
          "{",
          optional(
            seq(
              commaSep1(
                choice(
                  $.object_field_initializer,
                  $.shorthand_property,
                  $.spread_element,
                ),
              ),
              optional(","),
            ),
          ),
          "}",
        ),

      object_field_initializer: ($) =>
        seq(
          field("name", choice($._field_identifier, $.string_literal)),
          ":",
          field("value", $._expression),
        ),

      shorthand_property: ($) => field("name", $.identifier),

      struct_literal: ($) =>
        prec(
          PREC.STRUCT,
          seq(
            field("type", choice($.identifier, $.field_expression)),
            "{",
            optional(
              seq(commaSep1($.struct_field_initializer), optional(",")),
            ),
            "}",
          ),
        ),

      struct_field_initializer: ($) =>
        seq(
          field("name", $._field_identifier),
          ":",
          field("value", $._expression),
        ),

      if_expression: ($) =>
        prec.right(
          seq(
            "if",
            "(",
            field("condition", $._expression),
            ")",
            field("consequence", $._expression),
            "else",
            field("alternative", $._expression),
          ),
        ),

      match_expression: ($) =>
        seq(
          "match",
          "(",
          field("subject", $._expression),
          ")",
          "{",
          repeat(
            choice(
              seq($.match_arm, ","),
              seq($.match_block_arm, optional(",")),
            ),
          ),
          optional($.match_arm),
          "}",
        ),

      match_arm: ($) =>
        seq(
          field("pattern", $.match_pattern),
          "=>",
          field("body", $._expression),
        ),

      match_block_arm: ($) =>
        seq(
          field("pattern", $.match_pattern),
          "=>",
          field("body", $.block),
        ),

      match_pattern: ($) =>
        choice(
          "else",
          $.null_literal,
          $.boolean_literal,
          $.integer_literal,
          $.string_literal,
          $.variant_pattern,
          $.binding_pattern,
          $.identifier,
        ),

      variant_pattern: ($) =>
        seq(
          ".",
          field("name", $.identifier),
          optional(seq("(", field("binding", $.identifier), ")")),
        ),

      binding_pattern: ($) => seq("(", field("binding", $.identifier), ")"),

      function_expression: ($) =>
        prec.right(
          seq(
            optional("async"),
            "fn",
            field("parameters", $.parameter_list),
            optional(field("return_type", $._type)),
            choice(
              field("body", $.block),
              seq("=>", field("body", $._expression)),
            ),
          ),
        ),

      try_expression: ($) => prec.right(PREC.UNARY, seq("try", $._expression)),

      await_expression: ($) =>
        prec.right(PREC.UNARY, seq("await", $._expression)),

      catch_expression: ($) =>
        prec.right(
          PREC.CATCH,
          seq(
            field("left", $._expression),
            "catch",
            optional(seq("|", field("error", $.identifier), "|")),
            field("right", choice($.block, $._expression)),
          ),
        ),

      orelse_expression: ($) =>
        prec.left(
          PREC.ORELSE,
          seq(
            field("left", $._expression),
            "orelse",
            field("right", $._expression),
          ),
        ),

      field_expression: ($) =>
        prec.left(
          PREC.POSTFIX,
          seq(
            field("object", $._expression),
            ".",
            field("field", $._field_identifier),
          ),
        ),

      optional_field_expression: ($) =>
        prec.left(
          PREC.POSTFIX,
          seq(
            field("object", $._expression),
            "?.",
            field("field", $._field_identifier),
          ),
        ),

      index_expression: ($) =>
        prec.left(
          PREC.POSTFIX,
          seq(
            field("object", $._expression),
            "[",
            field("index", $._expression),
            "]",
          ),
        ),

      call_expression: ($) =>
        prec.left(
          PREC.POSTFIX,
          seq(
            field("function", $._expression),
            field("arguments", $.argument_list),
          ),
        ),

      cast_expression: ($) =>
        prec.left(
          PREC.POSTFIX,
          seq(
            field("type", $.primitive_type),
            "(",
            field("value", $._expression),
            ")",
          ),
        ),

      argument_list: ($) =>
        seq(
          "(",
          optional(
            seq(
              commaSep1(
                isScript ? choice($._expression, $.spread_element) : $._expression,
              ),
              optional(","),
            ),
          ),
          ")",
        ),

      new_expression: ($) =>
        prec.right(
          PREC.POSTFIX,
          seq(
            "new",
            field("callee", choice($.identifier, $.field_expression)),
            optional(field("arguments", $.argument_list)),
          ),
        ),

      unary_expression: ($) =>
        prec.right(
          PREC.UNARY,
          seq(
            field("operator", isScript ? choice("not", "!", "~", "-", "typeof", "delete") : choice("not", "!", "~", "-")),
            field("operand", $._expression),
          ),
        ),

      binary_expression: ($) =>
        choice(
          prec.left(PREC.MUL, seq(field("left", $._expression), field("operator", choice("*", "/", "%")), field("right", $._expression))),
          prec.left(PREC.ADD, seq(field("left", $._expression), field("operator", choice("+", "-", "++")), field("right", $._expression))),
          prec.left(PREC.SHIFT, seq(field("left", $._expression), field("operator", choice("<<", ">>")), field("right", $._expression))),
          prec.left(PREC.BIT_AND, seq(field("left", $._expression), field("operator", "&"), field("right", $._expression))),
          prec.left(PREC.BIT_XOR, seq(field("left", $._expression), field("operator", "^"), field("right", $._expression))),
          prec.left(PREC.BIT_OR, seq(field("left", $._expression), field("operator", "|"), field("right", $._expression))),
          prec.left(PREC.COMPARE, seq(field("left", $._expression), field("operator", choice("<", "<=", ">", ">=")), field("right", $._expression))),
          prec.left(PREC.EQUALITY, seq(field("left", $._expression), field("operator", choice("==", "!=")), field("right", $._expression))),
          prec.left(PREC.AND, seq(field("left", $._expression), field("operator", "and"), field("right", $._expression))),
          prec.left(PREC.OR, seq(field("left", $._expression), field("operator", "or"), field("right", $._expression))),
        ),

      // --- JSX (only enabled in .xz) ---

      ...(isJsx
        ? {
            jsx_element: ($) =>
              seq(
                field("open_tag", $.jsx_opening_element),
                repeat($._jsx_child),
                field("close_tag", $.jsx_closing_element),
              ),

            jsx_opening_element: ($) =>
              seq(
                "<",
                field("name", $._jsx_element_name),
                repeat($._jsx_attribute),
                ">",
              ),

            jsx_closing_element: ($) =>
              seq("</", field("name", $._jsx_element_name), ">"),

            jsx_self_closing_element: ($) =>
              seq(
                "<",
                field("name", $._jsx_element_name),
                repeat($._jsx_attribute),
                "/>",
              ),

            jsx_fragment: ($) =>
              seq("<>", repeat($._jsx_child), "</>"),

            _jsx_element_name: ($) =>
              choice($.identifier, $.jsx_member_expression),

            jsx_member_expression: ($) =>
              seq(
                field("object", choice($.identifier, $.jsx_member_expression)),
                ".",
                field("property", $.identifier),
              ),

            _jsx_attribute: ($) =>
              choice($.jsx_attribute, $.jsx_spread_attribute),

            jsx_attribute: ($) =>
              seq(
                field("name", $.jsx_attribute_name),
                optional(
                  seq(
                    "=",
                    field("value", choice($.string_literal, $.jsx_expression)),
                  ),
                ),
              ),

            jsx_attribute_name: (_) => /[A-Za-z_][A-Za-z0-9_-]*/,

            jsx_spread_attribute: ($) => seq("{", "...", $._expression, "}"),

            _jsx_child: ($) =>
              choice(
                $.jsx_text,
                $.jsx_element,
                $.jsx_self_closing_element,
                $.jsx_fragment,
                $.jsx_expression,
              ),

            jsx_expression: ($) => seq("{", optional($._expression), "}"),

            jsx_text: (_) => /[^{}<>\s][^{}<>\n]*/,
          }
        : {}),

      // --- Tokens ---

      integer_literal: (_) =>
        token(choice(/0[xX][0-9a-fA-F_]+/, /0[bB][01_]+/, /[0-9][0-9_]*/)),

      float_literal: (_) =>
        token(/[0-9][0-9_]*\.[0-9][0-9_]*([eE][+-]?[0-9]+)?/),

      boolean_literal: (_) => choice("true", "false"),

      null_literal: (_) => "null",

      undefined_literal: (_) => "undefined",

      string_literal: ($) =>
        seq(
          '"',
          repeat(choice($.escape_sequence, token.immediate(prec(1, /[^"\\\n]+/)))),
          '"',
        ),

      template_string: ($) =>
        seq(
          "`",
          repeat(
            choice(
              $.template_substitution,
              $.escape_sequence,
              $.template_chars,
            ),
          ),
          "`",
        ),

      template_chars: (_) => token.immediate(prec(1, /[^`\\$]+/)),

      template_substitution: ($) =>
        seq(token.immediate("${"), $._expression, "}"),

      escape_sequence: (_) =>
        token.immediate(
          seq(
            "\\",
            choice(
              /[^xuU]/,
              /x[0-9a-fA-F]{2}/,
              /u\{[0-9a-fA-F]{1,6}\}/,
            ),
          ),
        ),

      identifier: (_) =>
        isScript ? /[A-Za-z_$][A-Za-z0-9_$]*/ : /[A-Za-z_][A-Za-z0-9_]*/,
      _type_identifier: ($) => alias($.identifier, $.type_identifier),
      _field_identifier: ($) => alias($.identifier, $.field_identifier),
    },
  });
};
