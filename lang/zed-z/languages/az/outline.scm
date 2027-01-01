(function_declaration
  "pub"? @context
  ["export" "inline" "noinline"]? @context
  "fn" @context
  name: (identifier) @name) @item
