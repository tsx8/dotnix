def server_map:
  if type != "object" then error("Pi MCP configuration must be an object")
  elif has("mcpServers") then
    if (.mcpServers | type) == "object" then .mcpServers
    else error("Pi MCP mcpServers must be an object") end
  else {} end;

# Pi ignores unknown root keys at runtime and keeps them when writing mcp.json.
def valid_marks:
  type == "object" and keys == ["servers", "version"] and .version == 1
  and (.servers | type == "object" and all(to_entries[];
    (.key | test("^[a-zA-Z0-9_-]+$"))
    and (.value == "retained" or (.value | type == "string" and test("^[0-9a-f]{64}$")))));

# Keep toolExposure pattern order, which affects which wildcard wins.
def same_entry($left; $right):
  $left == $right
  and ($left.toolExposure | keys_unsorted) == ($right.toolExposure | keys_unsorted);

# A retry can see the new revision on disk before Home Manager advances its generation.
def untouched($entry; $mark; $name; $current; $previous):
  $mark != null and $mark != "retained"
  and (($current.revisions[$name] == $mark and same_entry($entry; $current.mcpServers[$name]))
    or ($previous.revisions[$name] == $mark and same_entry($entry; $previous.mcpServers[$name])));

def warn($message): ($message + "\n" | stderr) as $_ | .;

def merge_server($name; $declared):
  if type != "object" then
    error("Pi MCP server '\($name)' must be an object")
  elif has("url") or has("headers") or has("auth") or has("oauth") or (has("type") and .type != "stdio") then
    error("Pi MCP server '\($name)' has transport settings incompatible with declared stdio")
  else (. * $declared) | .toolExposure = $declared.toolExposure end;

$dynamic.config as $config
| $dynamic.previous as $previous
| $static.config as $current
| ($config | server_map) as $existing
| ($config | has("_dotnixMcp")) as $has_marks
| ($config._dotnixMcp | valid_marks) as $valid
| (if $valid then $config._dotnixMcp.servers else {} end) as $marks
| $config
| if $has_marks and ($valid | not) then
    warn("Pi MCP: unrecognized _dotnixMcp metadata; leaving it and undeclared servers untouched")
  else . end
| reduce (($existing + $current.mcpServers) | keys_unsorted[]) as $name (
    {mcpServers: $existing, marks: {}};
    $current.mcpServers[$name] as $declared
    | $existing[$name] as $entry
    | untouched($entry; $marks[$name]; $name; $current; $previous) as $untouched
    | if $declared != null then
        if ($existing | has($name) | not) or $untouched then
          .mcpServers[$name] = $declared | .marks[$name] = $current.revisions[$name]
        else
          .mcpServers[$name] |= merge_server($name; $declared) | .marks[$name] = "retained"
        end
      elif $untouched then del(.mcpServers[$name])
      elif $marks[$name] != null or $previous.revisions[$name] != null then
        warn("Pi MCP: kept withdrawn server '\($name)' (not provably unchanged and created by dotnix)")
      else . end) as $merged
| if has("mcpServers") or $merged.mcpServers != {} then .mcpServers = $merged.mcpServers else . end
| if $has_marks and ($valid | not) then .
  elif $merged.marks == {} then del(._dotnixMcp)
  else ._dotnixMcp = {version: 1, servers: $merged.marks} end
