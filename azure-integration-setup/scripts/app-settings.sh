#!/usr/bin/env bash

settings_role() {
  local app_id=$1 scope=$2 mode=$3 checksum name description actions roles definition
  checksum=$(printf '%s' "$scope" | tr '[:upper:]' '[:lower:]' | cksum) || return
  name="Nullify App Settings $app_id ${checksum%% *}"
  description="Nullify CLI app settings for $app_id"
  actions='["Microsoft.Web/sites/config/list/action","Microsoft.Web/sites/slots/config/list/action"]'
  roles=$(az role definition list --scope "$scope" --name "$name" -o json) || return
  if [[ "$roles" == "[]" ]]; then
    [[ "$mode" == install ]] || return 0
    definition=$(jq -cn --arg name "$name" --arg description "$description" --arg scope "$scope" --argjson actions "$actions" \
      '{Name:$name, Description:$description, IsCustom:true, Actions:$actions, AssignableScopes:[$scope]}') || return
    roles=$(az role definition create --role-definition "$definition" -o json | jq -c '[.]') || return
  fi

  jq -er --arg name "$name" --arg description "$description" --arg scope "$scope" --argjson actions "$actions" '
    select(length == 1) | .[0] |
    select(.roleName == $name and .roleType == "CustomRole" and .description == $description and
           (.assignableScopes | map(ascii_downcase)) == [$scope | ascii_downcase] and (.permissions | length) == 1 and
           (.permissions[0] | (.actions | sort) == ($actions | sort) and
            ([.notActions[]?, .dataActions[]?, .notDataActions[]?] | length) == 0)) |
    .roleName
  ' <<<"$roles" || { echo "Unexpected role definition for $name at $scope" >&2; return 1; }
}
