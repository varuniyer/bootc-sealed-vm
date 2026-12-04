# check-plan.sh runs this over the plan it applied and the snapshot Stalwart then exported, and it
# prints one line for each value the plan sets that the snapshot lacks or holds otherwise.
def differences($want; $got; $path):
  # A "#" reference names an object by its plan id, which the snapshot replaces with its own.
  if ($want | type) == "string" and ($want | startswith("#")) then empty
  elif ($want | type) == "object" then
    if ($got | type) != "object" then "\($path): stored \($got | tojson)"
    # Stalwart numbers a list's items again, so each planned item may match any stored item.
    elif ($want | length) > 0 and all($want | keys[]; test("^[0-9]+$")) then
      $want | to_entries[] | . as $item | select(any($got[]; [differences($item.value; .; "")] == []) | not) | "\($path).\($item.key): no stored item matches"
    else
      $want | to_entries[] | . as $entry | if $got | has($entry.key) then differences($entry.value; $got[$entry.key]; "\($path).\($entry.key)") else "\($path).\($entry.key): not stored" end
    end
  # Stalwart masks a password hash even under --include-secrets.
  elif $want == $got or (($want | type) == "string" and $got == "****") then empty
  else "\($path): plan \($want | tojson), stored \($got | tojson)"
  end;

(reduce $snapshot[] as $op ({}; .[$op.object] += (if $op["@type"] == "update" then [$op.value] else [$op.value[]] end))) as $stored
| $plan[] | select(.["@type"] != "create") | . as $op
| (if .["@type"] == "update" then {($op.object): .value} else (.value | with_entries(.key = "\($op.object) \(.key)")) end) | to_entries[]
| .key as $label | .value as $want
| [$stored[$op.object][]? | select(. as $got | all($op.matchOn[]?; $got[.] == $want[.]))] as $candidates
| if $candidates == [] then "\($label): not stored" else $candidates | map([differences($want; .; $label)]) | min_by(length)[] end
