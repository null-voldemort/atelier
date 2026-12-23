# Searchable theme library and revision-backed preset organization.

library_normalize_tags() {
  local -a requested=() normalized=()
  local -A seen=()
  local raw tag
  for raw in "$@"; do
    IFS=',' read -ra requested <<< "$raw"
    for tag in "${requested[@]}"; do
      tag=${tag,,}
      [[ $tag =~ ^[a-z0-9][a-z0-9-]{0,23}$ ]] || {
        die "invalid tag '$tag'; use lowercase letters, numbers and hyphens"; return 1;
      }
      [[ -z ${seen[$tag]+x} ]] || { die "duplicate tag '$tag'"; return 1; }
      seen[$tag]=1
      normalized+=("$tag")
      (( ${#normalized[@]} <= 8 )) || { die 'a preset can have at most 8 tags'; return 1; }
    done
  done
  (( ${#normalized[@]} > 0 )) || { die 'provide at least one tag or use --clear'; return 1; }
  local IFS=,
  printf '%s' "${normalized[*]}"
}

library_tag_contains() {
  local tags=${1:-} sought=${2:-} tag
  local -a tag_values=()
  [ -n "$tags" ] || return 1
  IFS=',' read -ra tag_values <<< "$tags"
  for tag in "${tag_values[@]}"; do [ "$tag" = "$sought" ] && return 0; done
  return 1
}

library_list() {
  local tag_filter='' collection_filter='' query='' arg id file name tags collection description source status haystack
  while (( $# )); do
    case $1 in
      --tag) (( $# >= 2 )) || { die '--tag requires a value'; return 1; }; tag_filter=${2,,}; shift 2 ;;
      --collection) (( $# >= 2 )) || { die '--collection requires a value'; return 1; }; collection_filter=${2,,}; shift 2 ;;
      --query|-q) (( $# >= 2 )) || { die '--query requires text'; return 1; }; query="$query ${*:2}"; break ;;
      *) die "unknown library option: $1"; return 1 ;;
    esac
  done
  query=${query# }
  if [ -n "$tag_filter" ]; then [[ $tag_filter =~ ^[a-z0-9][a-z0-9-]{0,23}$ ]] || { die 'invalid tag filter'; return 1; }; fi
  if [ -n "$collection_filter" ]; then [[ $collection_filter =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { die 'invalid collection filter'; return 1; }; fi
  printf '%-22s %-20s %-16s %-28s %-9s %s\n' 'NAME' 'ID' 'COLLECTION' 'TAGS' 'SOURCE' 'STATUS'
  local found=0
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    file=$(preset_file "$id") || continue
    validate "$file" >/dev/null 2>&1 || continue
    name=$(read_key "$file" name)
    tags=$(read_key "$file" tags)
    collection=$(read_key "$file" collection)
    description=$(read_key "$file" description)
    collection=${collection:-uncategorized}
    [ -z "$tag_filter" ] || library_tag_contains "$tags" "$tag_filter" || continue
    [ -z "$collection_filter" ] || [ "$collection" = "$collection_filter" ] || continue
    if [ -n "$query" ]; then
      haystack="${id} ${name} ${description} ${tags} ${collection}"
      [[ ${haystack,,} == *"${query,,}"* ]] || continue
    fi
    source=$(preset_source_kind "$file")
    status=Available
    [ "$id" = "$(active)" ] && status=Active
    printf '%-22.22s %-20s %-16.16s %-28.28s %-9s %s\n' "$name" "$id" "$collection" "${tags:--}" "$source" "$status"
    found=1
  done < <(preset_ids)
  (( found )) || printf 'No themes match the selected filters.\n'
}

library_search() {
  (( $# > 0 )) || { die 'usage: atelier library search <text>'; return 1; }
  library_list --query "$*"
}

library_collections() {
  local id file collection
  local -A seen=()
  local count=0
  printf '%-20s %s\n' 'COLLECTION' 'THEMES'
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    file=$(preset_file "$id") || continue
    validate "$file" >/dev/null 2>&1 || continue
    collection=$(read_key "$file" collection)
    collection=${collection:-uncategorized}
    seen[$collection]=$(( ${seen[$collection]:-0} + 1 ))
  done < <(preset_ids)
  for collection in $(printf '%s\n' "${!seen[@]}" | sort); do
    printf '%-20s %s\n' "$collection" "${seen[$collection]}"
    count=$((count + seen[$collection]))
  done
  (( count )) || printf 'No themes found.\n'
}

library_set_tags() {
  local id=${1:-} value file
  shift || true
  file=$(personal_preset_file "$id") || { die 'tags can only be changed on personal presets'; return 1; }
  if (( $# == 1 )) && [ "$1" = --clear ]; then value=''
  else value=$(library_normalize_tags "$@") || return 1; fi
  revise_preset "$id" tags "$value"
}

library_add_tag() {
  local id=${1:-} tag=${2:-} file tags
  [ -n "$tag" ] || { die 'usage: atelier library tag-add <id> <tag>'; return 1; }
  file=$(personal_preset_file "$id") || { die 'tags can only be changed on personal presets'; return 1; }
  tags=$(read_key "$file" tags)
  if [ -n "$tags" ]; then
    library_tag_contains "$tags" "${tag,,}" && { die "tag already exists: ${tag,,}"; return 1; }
    library_set_tags "$id" "$tags,${tag,,}"
  else
    library_set_tags "$id" "${tag,,}"
  fi
}

library_remove_tag() {
  local id=${1:-} sought=${2,,} file tags tag result=()
  [ -n "$sought" ] || { die 'usage: atelier library tag-remove <id> <tag>'; return 1; }
  file=$(personal_preset_file "$id") || { die 'tags can only be changed on personal presets'; return 1; }
  tags=$(read_key "$file" tags)
  library_tag_contains "$tags" "$sought" || { die "tag not found: $sought"; return 1; }
  IFS=',' read -ra _atelier_tags <<< "$tags"
  for tag in "${_atelier_tags[@]}"; do [ "$tag" = "$sought" ] || result+=("$tag"); done
  if (( ${#result[@]} )); then library_set_tags "$id" "${result[@]}"
  else library_set_tags "$id" --clear; fi
}

library_set_collection() {
  local id=${1:-} collection=${2:-} file
  file=$(personal_preset_file "$id") || { die 'collections can only be changed on personal presets'; return 1; }
  if [ "$collection" = --clear ]; then collection=''
  elif [[ ! $collection =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]]; then
    die 'collection must use 1–32 lowercase letters, numbers or hyphens'; return 1
  fi
  revise_preset "$id" collection "$collection"
}

library_command() {
  local action=${1:-}
  shift || true
  case $action in
    list|browse) library_list "$@" ;;
    search) library_search "$@" ;;
    collections) library_collections ;;
    info) [ -n "${1:-}" ] || { die 'usage: atelier library info <id>'; return 1; }; preset_info "$1" ;;
    tags) [ -n "${1:-}" ] || { die 'usage: atelier library tags <id> <tag,...|--clear>'; return 1; }; local id=$1; shift; library_set_tags "$id" "$@" ;;
    tag-add) library_add_tag "${1:-}" "${2:-}" ;;
    tag-remove) library_remove_tag "${1:-}" "${2:-}" ;;
    collection) [ -n "${1:-}" ] || { die 'usage: atelier library collection <id> <name|--clear>'; return 1; }; local id=$1; shift; [ -n "${1:-}" ] || { die 'provide a collection or --clear'; return 1; }; library_set_collection "$id" "$1" ;;
    *) die 'usage: atelier library <list|search|collections|info|tags|tag-add|tag-remove|collection> ...'; return 1 ;;
  esac
}
