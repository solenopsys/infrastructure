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
"async" @keyword.coroutine
"await" @keyword.coroutine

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
  "while"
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

; JSX Tags & Attributes
(jsx_opening_element
  name: (identifier) @tag)
(jsx_closing_element
  name: (identifier) @tag)
(jsx_self_closing_element
  name: (identifier) @tag)

(jsx_opening_element
  name: (identifier) @type
  (#match? @type "^[A-Z]"))
(jsx_closing_element
  name: (identifier) @type
  (#match? @type "^[A-Z]"))
(jsx_self_closing_element
  name: (identifier) @type
  (#match? @type "^[A-Z]"))

(jsx_attribute
  name: (jsx_attribute_name) @attribute)

(jsx_text) @string.special

[
  "<" ">" "</" "/>" "<>" "</>"
] @punctuation.bracket

; Functions
(function_declaration
  name: (identifier) @function.definition)

(call_expression
  function: (identifier) @function.call)

(call_expression
  function: (field_expression
    field: (field_identifier) @function.call))

(call_expression
  function: (optional_field_expression
    field: (field_identifier) @function.call))

(cast_expression
  type: (primitive_type) @type.builtin)

; Parameters & Variables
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
(shorthand_property name: (identifier) @property)

; Literals
(integer_literal) @number
(float_literal) @number.float
(boolean_literal) @boolean
(null_literal) @constant.builtin
(undefined_literal) @constant.builtin
(string_literal) @string
(template_string) @string
(escape_sequence) @string.escape

; Operators
[
  "=" "+=" "-=" "*=" "/=" "%=" "&=" "|=" "^=" "<<=" ">>="
  "+" "-" "*" "/" "%" "++"
  "==" "!=" "<" "<=" ">" ">="
  "&" "|" "^" "<<" ">>"
  "!" "~" "?" "?." ".." "..." "=>"
] @operator

; Punctuation
[
  "(" ")" "[" "]" "{" "}"
] @punctuation.bracket

[
  "," ":" ";" "."
] @punctuation.delimiter

(template_substitution
  "${" @punctuation.special
  "}" @punctuation.special)

(jsx_expression
  "{" @punctuation.special
  "}" @punctuation.special)
