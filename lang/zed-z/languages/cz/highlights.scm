; Comments
(comment) @comment

((comment) @comment.documentation
  (#match? @comment.documentation "^//(/|!)"))

; Keywords
[
  "const"
  "var"
  "type"
  "enum"
  "union"
  "error"
] @keyword

"fn" @keyword.function
"pub" @keyword.modifier

[
  "import"
  "from"
  "as"
] @keyword.import

[
  "if"
  "else"
  "match"
] @keyword.conditional

[
  "for"
  "in"
  "break"
  "continue"
] @keyword.repeat

"return" @keyword.return

[
  "try"
  "catch"
] @keyword.exception

[
  "and"
  "or"
  "not"
  "orelse"
] @keyword.operator

; Types
(primitive_type) @type.builtin
(bounded_string_type "string" @type.builtin)
(type_identifier) @type

; Contract builtins
((call_expression
  function: (identifier) @function.builtin)
  (#any-of? @function.builtin "emit" "log" "reject" "sender" "assert"))

; Functions
(function_declaration
  name: (identifier) @function.definition)

(call_expression
  function: (identifier) @function.call)

(call_expression
  function: (field_expression
    field: (field_identifier) @function.call))

(cast_expression
  type: (primitive_type) @type.builtin)

; Parameters & Variants
(parameter
  name: (identifier) @variable.parameter)

(variant_pattern
  name: (identifier) @constant)

(variant_pattern
  binding: (identifier) @variable.parameter)

(binding_pattern
  binding: (identifier) @variable.parameter)

(enum_literal
  name: (identifier) @constant)

(error_value
  name: (identifier) @constant)

(enum_variant
  name: (identifier) @constant)

(union_variant
  name: (identifier) @constant)

(error_declaration
  variant: (identifier) @constant)

; Fields & Properties
(field_identifier) @property

; Literals
(integer_literal) @number
(boolean_literal) @boolean
(null_literal) @constant.builtin
(string_literal) @string
(escape_sequence) @string.escape

; Operators
[
  "=" "+=" "-=" "*=" "/=" "%=" "&=" "|=" "^=" "<<=" ">>="
  "+" "-" "*" "/" "%" "++"
  "==" "!=" "<" "<=" ">" ">="
  "&" "|" "^" "<<" ">>"
  "!" "~" "?" ".." "=>"
] @operator

; Punctuation
[
  "(" ")" "[" "]" "{" "}"
] @punctuation.bracket

[
  "," ":" ";" "."
] @punctuation.delimiter
