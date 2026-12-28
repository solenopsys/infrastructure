(type_declaration
  "pub"? @context
  "type" @context
  name: (type_identifier) @name) @item

(enum_declaration
  "pub"? @context
  "enum" @context
  name: (type_identifier) @name) @item

(union_declaration
  "pub"? @context
  "union" @context
  name: (type_identifier) @name) @item

(error_declaration
  "pub"? @context
  "error" @context
  name: (type_identifier) @name) @item

(function_declaration
  "pub"? @context
  "async"? @context
  "fn" @context
  name: (identifier) @name) @item
