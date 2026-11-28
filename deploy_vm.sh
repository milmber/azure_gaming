#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  printf 'Usage: %s\n' "${0##*/}" >&2
}

if [[ $# -ne 0 ]]; then
  usage
  exit 2
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
template_file="$script_dir/src/azuredeploy.json"

for command_name in az python3; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Error: required command not found: %s\n' "$command_name" >&2
    exit 1
  fi
done

if [[ ! -f $template_file ]]; then
  printf 'Error: ARM template not found: %s\n' "$template_file" >&2
  exit 1
fi

if ! az account show --output none >/dev/null 2>&1; then
  printf 'Error: sign in to Azure first with "az login".\n' >&2
  exit 1
fi

detected_ip=""
if command -v curl >/dev/null 2>&1; then
  detected_ip=$(curl -4fsS --max-time 5 https://api.ipify.org 2>/dev/null || true)
fi

normalize_ipv4_cidr() {
  python3 -c '
import ipaddress
import sys

value = sys.argv[1]
if "/" not in value:
    value += "/32"
network = ipaddress.ip_network(value, strict=False)
if network.version != 4:
    raise SystemExit(1)
print(network)
' "$1" 2>/dev/null
}

if [[ -n $detected_ip ]] && ! detected_ip=$(normalize_ipv4_cidr "$detected_ip"); then
  detected_ip=""
fi
if [[ -z $detected_ip ]]; then
  printf 'Could not detect your public IPv4 address; enter it manually.\n'
fi

while :; do
  if [[ -n $detected_ip ]]; then
    printf 'Source IPv4 address or CIDR [%s]: ' "$detected_ip"
    IFS= read -r source_address
    source_address=${source_address:-$detected_ip}
  else
    printf 'Source IPv4 address or CIDR: '
    IFS= read -r source_address
  fi

  if source_prefix=$(normalize_ipv4_cidr "$source_address"); then
    break
  fi
  printf 'Enter a valid IPv4 address or CIDR (for example, 203.0.113.10/32).\n' >&2
done

locations=$(az account list-locations \
  --query "[?metadata.regionType=='Physical'].[name, metadata.geographyGroup]" \
  --output tsv)
uk_regions=()
us_regions=()
europe_regions=()
south_africa_regions=()
while IFS=$'\t' read -r region geography; do
  [[ -n $region ]] || continue
  case $geography in
    UK|'United Kingdom') uk_regions+=("$region") ;;
    US|'United States') us_regions+=("$region") ;;
    Europe) europe_regions+=("$region") ;;
    Africa)
      if [[ $region == southafrica* ]]; then
        south_africa_regions+=("$region")
      fi
      ;;
  esac
done <<< "$locations"

if (( ${#uk_regions[@]} )); then
  printf 'UK: %s\n' "${uk_regions[*]}"
else
  printf 'UK: (no regions returned by Azure)\n'
fi
if (( ${#us_regions[@]} )); then
  printf 'US: %s\n' "${us_regions[*]}"
else
  printf 'US: (no regions returned by Azure)\n'
fi
if (( ${#europe_regions[@]} )); then
  printf 'Poland / Europe: %s\n' "${europe_regions[*]}"
else
  printf 'Poland / Europe: (no regions returned by Azure)\n'
fi
if (( ${#south_africa_regions[@]} )); then
  printf 'South Africa: %s\n' "${south_africa_regions[*]}"
else
  printf 'South Africa: (no regions returned by Azure)\n'
fi

while :; do
  printf 'Azure region: '
  IFS= read -r location
  selected_region=false
  for region in "${uk_regions[@]}" "${us_regions[@]}" "${europe_regions[@]}" "${south_africa_regions[@]}"; do
    if [[ $location == "$region" ]]; then
      selected_region=true
      break
    fi
  done
  if [[ $selected_region == true ]]; then
    break
  fi
  printf 'Choose one of the Azure regions listed above.\n' >&2
done

sku_json=$(az vm list-skus \
  --location "$location" \
  --resource-type virtualMachines \
  --output json)
available_skus=()
while IFS= read -r sku_name; do
  [[ -n $sku_name ]] && available_skus+=("$sku_name")
done < <(python3 -c '
import json
import sys

region = sys.argv[1].lower()
skus = json.load(sys.stdin)

def available(sku):
    for restriction in sku.get("restrictions") or []:
        if restriction.get("type") != "Location":
            continue
        info = restriction.get("restrictionInfo") or {}
        restricted = (restriction.get("values") or []) + (info.get("locations") or [])
        if region in {location.lower() for location in restricted}:
            return False
    return True

for sku in sorted(skus, key=lambda item: item.get("name", "").lower()):
    name = sku.get("name", "")
    if not name.lower().startswith("standard_n") or not available(sku):
        continue
    print(name)
' "$location" <<< "$sku_json")

if (( ${#available_skus[@]} == 0 )); then
  printf 'Error: no available Standard_N VM sizes were found in region "%s".\n' "$location" >&2
  exit 1
fi

printf 'Available VM sizes in %s:\n' "$location"
printf '  %s\n' "${available_skus[@]}"

printf 'VM size [Standard_NV6ads_A10_v5]: '
IFS= read -r vm_size
vm_size=${vm_size:-Standard_NV6ads_A10_v5}

selected_sku=false
for sku_name in "${available_skus[@]}"; do
  if [[ $vm_size == "$sku_name" ]]; then
    selected_sku=true
    break
  fi
done
if [[ $selected_sku != true ]]; then
  printf 'Error: VM size "%s" is not available in region "%s". Choose one of the listed sizes.\n' "$vm_size" "$location" >&2
  exit 1
fi

resource_group="rg-gaming-$location"

printf 'Administrator username [vm-admin]: '
IFS= read -r admin_username
if [[ -z $admin_username ]]; then
  admin_username=vm-admin
fi

IFS= read -r -s -p 'Administrator password (leave blank to generate one): ' admin_password
printf '\n'
if [[ -z $admin_password ]]; then
  admin_password=$(python3 -c '
import secrets
import string

groups = (string.ascii_lowercase, string.ascii_uppercase, string.digits, "!@#$%^&*()-_=+[]{}:,.?")
password = [secrets.choice(group) for group in groups]
alphabet = "".join(groups)
password.extend(secrets.choice(alphabet) for _ in range(20))
secrets.SystemRandom().shuffle(password)
print("".join(password))
')
  printf 'Generated a secure administrator password.\n'
else
  IFS= read -r -s -p 'Confirm password: ' password_confirmation
  printf '\n'
  if [[ $admin_password != "$password_confirmation" ]]; then
    printf 'Error: passwords must match.\n' >&2
    exit 1
  fi
fi
unset password_confirmation

umask 077
parameters_file=$(mktemp "${TMPDIR:-/tmp}/azure-gaming-parameters.XXXXXX")
trap 'rm -f -- "$parameters_file"' EXIT

printf '%s\n' "$admin_username" "$admin_password" "$location" "$source_prefix" "$vm_size" |
  python3 -c '
import json
import sys

username, password, location, source_prefix, vm_size = sys.stdin.read().splitlines()
json.dump({
    "adminUsername": {"value": username},
    "adminPassword": {"value": password},
    "location": {"value": location},
    "sourceAddressPrefix": {"value": source_prefix},
    "vmSize": {"value": vm_size},
}, sys.stdout)
' > "$parameters_file"

printf 'Creating resource group %s in %s...\n' "$resource_group" "$location"
az group create \
  --name "$resource_group" \
  --location "$location" \
  --output none

deployment_name="gaming-vm-$(date -u +%Y%m%dT%H%M%SZ)"
printf 'Deploying the gaming VM (this can take several minutes)...\n'
az deployment group create \
  --name "$deployment_name" \
  --resource-group "$resource_group" \
  --template-file "$template_file" \
  --parameters "@$parameters_file" \
  --output none

vm_name=$(az deployment group show \
  --name "$deployment_name" \
  --resource-group "$resource_group" \
  --query properties.outputs.vmName.value \
  --output tsv)
public_ip_name=$(az deployment group show \
  --name "$deployment_name" \
  --resource-group "$resource_group" \
  --query properties.outputs.publicIPName.value \
  --output tsv)
public_ip=$(az network public-ip show \
  --resource-group "$resource_group" \
  --name "$public_ip_name" \
  --query ipAddress \
  --output tsv)

printf '\nDeployment complete.\n'
printf 'VM: %s\nPublic IP: %s\nUsername: %s\nPassword: %s\n' "$vm_name" "$public_ip" "$admin_username" "$admin_password"
printf 'Allowed source: %s\n' "$source_prefix"
printf 'Connect with Remote Desktop using the credentials above.\n'
