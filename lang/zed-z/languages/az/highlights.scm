(comment) @comment
[(architecture) (features)] @attribute
["pub" "export" "inline" "noinline" "volatile"] @keyword.modifier
["asm" "callconv"] @keyword
"fn" @keyword.function
"return" @keyword.return

(identifier) @variable
(function_declaration name: (identifier) @function.definition)
(parameter name: (identifier) @variable.parameter)
(asm_input_item . (identifier) @variable.parameter)
(asm_output_item . (identifier) @variable.parameter)
(field_expression member: (identifier) @property)
(builtin_type) @type.builtin
(builtin_identifier) @function.builtin
(boolean) @boolean
(integer) @number
(string) @string
(multiline_string) @string
(escape_sequence) @string.escape

(mnemonic) @function.builtin
(register) @variable.builtin
(operand_reference) @variable.parameter
(immediate) @number
(asm_symbol) @label
(asm_punctuation) @punctuation.delimiter
(asm_separator) @string.escape

["[" "]" "(" ")" "{" "}"] @punctuation.bracket
[";" "." "," ":" "->"] @punctuation.delimiter
["*" "="] @operator
