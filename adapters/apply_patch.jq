.cwd as $cwd
| (.tool_input.command // .tool_input.input // "")
| split("\n")
| reduce .[] as $line ([];
    if ($line | test("^\\*\\*\\* (Add|Update) File: ")) then
        . + [{file_path: ($line | sub("^\\*\\*\\* (Add|Update) File: "; "")), content: ""}]
    elif ($line | test("^\\*\\*\\* Move to: ")) and length > 0 then
        .[-1].file_path = ($line | sub("^\\*\\*\\* Move to: "; ""))
    elif ($line | test("^\\*\\*\\* ")) then
        .
    elif ($line | startswith("+")) and length > 0 then
        .[-1].content += ($line[1:] + "\n")
    else
        .
    end)
| .[]
| .file_path |= (if startswith("/") or ($cwd // "") == "" then . else $cwd + "/" + . end)
| {tool_input: .}
