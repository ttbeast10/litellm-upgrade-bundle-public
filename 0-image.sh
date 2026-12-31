#!/usr/bin/env bash
# Moves the official 1.108.35 image to your registry. The image itself is not in this repository.
# bash 0-image.sh get [litellm-database|litellm|litellm-non_root]   where there is internet: downloads it into image/
# bash 0-image.sh push <full image name, with the tag v1.108.35>    where the registry is: loads it and pushes it
set -euo pipefail; cd "$(dirname "$0")"; V=v1.108.35
case "${1:-}" in
get) n=${2:-litellm-database}
  case "$n" in   # linux/amd64, pinned by digest
    litellm-database) d=sha256:8583bfb46c3c7bbdcc4afd5c191c6f39e98f1d511651465a4074b8a7206f1f8d;;
    litellm)          d=sha256:25b9ed51db0293486ee789939505cd96ff77eb1159b922914931917645a92813;;
    litellm-non_root) d=sha256:723d110c19724846b8c7596d56d5af9bf1fc35d8d34514322c712e6b21edff37;;
    *) echo "STOP  choose litellm-database, litellm or litellm-non_root"; exit 1;; esac
  docker pull -q "docker.io/litellm/$n@$d" >/dev/null; docker tag "litellm/$n@$d" "litellm/$n:$V"
  mkdir -p image; rm -f image/*.tar; docker save -o "image/$n-$V.tar" "litellm/$n:$V"; echo "OK    image/$n-$V.tar, $(du -h "image/$n-$V.tar" | cut -f1)";;
push) to=${2:?"write the full image name, for example  bash 0-image.sh push registry.example/litellm/litellm-database:$V"}
  f=$(ls image/*-$V.tar 2>/dev/null | head -1); [ -n "$f" ] || { echo "STOP  there is no image here. First, where there is internet: bash 0-image.sh get"; exit 1; }
  docker load -q -i "$f" >/dev/null; docker tag "litellm/$(basename "$f" "-$V.tar"):$V" "$to"; docker push -q "$to" >/dev/null; echo "OK    $to";;
*) sed -n '3,4s/^# //p' "$0"; exit 1;;
esac
