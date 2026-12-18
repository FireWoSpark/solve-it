#!/usr/bin/env bash
# Point this machine at the GitHub account you log in with through gh.
# Web login is the interactive step. After that, git identity, the gh git
# protocol, an SSH key, and ~/.ssh/config are set for that account.
# If the OAuth token exchange times out, --token prompts for a PAT instead.
#
# Usage:
#   setup-github-user.sh --switch
#   setup-github-user.sh --switch --token
#   setup-github-user.sh
#   setup-github-user.sh --email primary
#   setup-github-user.sh --email you@example.com --name "Your Name"
#
# GITHUB_SETUP_OFFLINE=1 skips keychain edits, ssh-add, and ssh -T.
# It exists so the script can be tested without touching a real login.

set -euo pipefail

host="github.com"
email_mode="noreply"
name_override=""
do_switch=0
skip_verify=0
offline=0
use_token=0
token_is_fine=0

usage() {
  cat <<'EOF'
用法: setup-github-user.sh [选项]

把本机的 git 用户、gh 的 git 协议和 GitHub SSH 配成当前 gh 登录的那个账号。
登录成功后，其余步骤会继续跑完。

选项:
  --switch             先登出本机上这个主机的 gh 账号，再登录新账号
  --token              不走浏览器授权，改为提示粘贴 personal access token
  --hostname HOST      GitHub 主机，默认 github.com
  --email noreply      使用 ID+用户名@users.noreply.github.com（默认）
  --email primary      使用 GitHub 上已验证的主邮箱
  --email ADDRESS      使用这个邮箱
  --name NAME          覆盖 GitHub 资料里的名字
  --skip-verify        不执行 ssh -T
  -h, --help           显示这段说明

不带 --switch 时，沿用已经登录且 token 有效的账号，只补齐本机配置。
token 无效时会重新登录。浏览器登录如果在交换 access_token 时超时，
脚本会改问你要不要粘贴 personal access token。
EOF
}

info() {
  printf '==> %s\n' "$*"
}

warn() {
  printf '警告: %s\n' "$*" >&2
}

die() {
  printf '错误: %s\n' "$*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --switch)
      do_switch=1
      shift
      ;;
    --token)
      use_token=1
      shift
      ;;
    --skip-verify)
      skip_verify=1
      shift
      ;;
    --hostname)
      [[ $# -ge 2 ]] || die "--hostname 需要一个主机名"
      host="$2"
      shift 2
      ;;
    --email)
      [[ $# -ge 2 ]] || die "--email 需要 noreply、primary 或一个邮箱地址"
      email_mode="$2"
      shift 2
      ;;
    --name)
      [[ $# -ge 2 ]] || die "--name 需要一个名字"
      name_override="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "无法识别的参数: $1（用 --help 查看）"
      ;;
  esac
done

if [[ "${GITHUB_SETUP_OFFLINE:-}" == "1" ]]; then
  offline=1
fi

case "$email_mode" in
  noreply|primary) ;;
  *@*) ;;
  *)
    die "--email 只能是 noreply、primary，或一个邮箱地址"
    ;;
esac

if [[ -z "$host" || "$host" == *" "* ]]; then
  die "主机名无效: ${host}"
fi

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"
}

require_cmd gh
require_cmd git
require_cmd ssh
require_cmd ssh-keygen

work="$(mktemp -d "${TMPDIR:-/tmp}/setup-github-user.XXXXXX")"
trap 'rm -rf "$work"' EXIT

auth_status=""

fetch_status() {
  auth_status="$(gh auth status --hostname "$host" 2>&1 || true)"
}

logged_in() {
  printf '%s\n' "$auth_status" | grep -q "Logged in to "
}

status_has_scope() {
  printf '%s\n' "$auth_status" | grep -q "$1"
}

known_accounts() {
  printf '%s\n' "$auth_status" \
    | sed -n 's/.*account \([A-Za-z0-9][-A-Za-z0-9]*\).*/\1/p' \
    | awk '!seen[$0]++'
}

logout_known_accounts() {
  local accounts account
  fetch_status
  accounts="$(known_accounts)"
  if [[ -z "$accounts" ]]; then
    info "本机上没有 ${host} 的 gh 登录，直接登录新账号"
    return 0
  fi
  for account in $accounts; do
    info "登出本机上的 ${host} 账号 ${account}"
    gh auth logout --hostname "$host" --user "$account"
  done
}

prompt_token() {
  local token
  {
    printf '==> 用 classic personal access token 登录 %s\n' "$host"
    printf '==> 打开 https://github.com/settings/tokens/new?scopes=repo,read:org,gist,admin:public_key,user:email&description=git-setup\n'
    printf '==> 选 classic token，确认勾选 repo、read:org、gist、admin:public_key、user:email\n'
    printf '==> 生成后只显示一次。粘贴到下面，终端不会回显。\n'
  } >&2
  if [[ -t 0 ]]; then
    printf 'token: ' >&2
    IFS= read -r -s token || true
    printf '\n' >&2
  else
    IFS= read -r token || true
  fi
  token="${token//$'\r'/}"
  token="${token#"${token%%[![:space:]]*}"}"
  token="${token%"${token##*[![:space:]]}"}"
  [[ -n "$token" ]] || return 1
  printf '%s' "$token"
}

token_login() {
  local token
  use_token=1
  token="$(prompt_token)" || die "没有读到 token"
  case "$token" in
    github_pat_*)
      token=""
      die "这是 fine-grained token，不能用来上传 SSH 公钥。请打开上面的链接，改选 Generate new token (classic) 后重新粘贴。"
      ;;
  esac
  info "正在校验 token 并写入 gh"
  printf '%s\n' "$token" | gh auth login --hostname "$host" --with-token
  token=""
}

web_login() {
  local status answer
  info "打开浏览器登录 ${host}"
  info "终端里如果提问，直接回车接受默认值。浏览器授权完成前，脚本会停在这里。"
  set +e
  gh auth login \
    --hostname "$host" \
    --git-protocol ssh \
    --web \
    --skip-ssh-key \
    --scopes "user:email,admin:public_key"
  status=$?
  set -e
  if [[ "$status" -eq 0 ]]; then
    return 0
  fi
  warn "浏览器登录没有完成。交换 access_token 超时时，可以改粘贴 personal access token。"
  if [[ ! -t 0 ]]; then
    warn "重新执行时加上 --token。脚本会提示你粘贴 token，输入时不会显示。"
    return "$status"
  fi
  printf '改用 personal access token 继续？[Y/n] ' >&2
  IFS= read -r answer || true
  case "$answer" in
    n|N|no|NO)
      return "$status"
      ;;
    *)
      token_login
      ;;
  esac
}

login_account() {
  if [[ "$use_token" -eq 1 ]]; then
    token_login
    return
  fi
  web_login
}

detect_token_kind() {
  local tok
  tok="$(gh auth token --hostname "$host" 2>/dev/null || true)"
  case "$tok" in
    github_pat_*) token_is_fine=1 ;;
    *) token_is_fine=0 ;;
  esac
  tok=""
}

ensure_scope() {
  local scope="$1"
  fetch_status
  if status_has_scope "$scope"; then
    return 0
  fi
  if [[ "$use_token" -eq 1 ]]; then
    die "这个 token 没有 ${scope} 权限。请重新生成 classic token，并勾选该权限。"
  fi
  info "补齐 token 权限 ${scope}"
  if ! gh auth refresh --hostname "$host" --scopes "$scope"; then
    die "没能补齐 ${scope}。可以加上 --token 重新执行，改为粘贴 personal access token。"
  fi
}

ensure_auth() {
  if [[ "$do_switch" -eq 1 ]]; then
    logout_known_accounts
    login_account
  fi

  fetch_status
  if ! logged_in; then
    login_account
    fetch_status
  fi
  if ! logged_in; then
    printf '%s\n' "$auth_status" >&2
    die "gh 还没有登录 ${host}"
  fi

  detect_token_kind
  if [[ "$token_is_fine" -eq 1 ]]; then
    die "当前登录的是 fine-grained token，无法上传 SSH 公钥。请重新执行并加上 --switch --token，粘贴 classic token。"
  fi

  ensure_scope "admin:public_key"
  if [[ "$email_mode" == "primary" ]]; then
    ensure_scope "user:email"
  fi
  fetch_status
  logged_in || die "刷新权限后登录状态丢失"
}

noreply_email() {
  local id="$1"
  local login="$2"
  if [[ "$host" != "github.com" ]]; then
    return 1
  fi
  printf '%s+%s@users.noreply.github.com' "$id" "$login"
}

read_identity() {
  local user_tsv rest primary_email email_err

  user_tsv="$(gh api user --jq '[.login, (.name // ""), (.id | tostring)] | @tsv')"
  login="${user_tsv%%$'\t'*}"
  rest="${user_tsv#*$'\t'}"
  profile_name="${rest%%$'\t'*}"
  user_id="${rest#*$'\t'}"

  [[ "$login" =~ ^[A-Za-z0-9][-A-Za-z0-9]*$ ]] || die "读到的用户名无效: ${login}"
  [[ "$user_id" =~ ^[0-9]+$ ]] || die "读到的用户 ID 无效: ${user_id}"

  if [[ -n "$name_override" ]]; then
    git_name="$name_override"
  elif [[ -n "$profile_name" ]]; then
    git_name="$profile_name"
  else
    git_name="$login"
  fi

  case "$email_mode" in
    noreply)
      git_email="$(noreply_email "$user_id" "$login")" \
        || die "主机 ${host} 没有 GitHub noreply 邮箱，请用 --email 指定"
      email_source="noreply"
      ;;
    primary)
      email_err="${work}/emails.err"
      primary_email="$(gh api user/emails --jq '[.[] | select(.verified == true and .primary == true) | .email] | first // empty' 2>"$email_err" || true)"
      if [[ -z "$primary_email" ]]; then
        if [[ -s "$email_err" ]]; then
          cat "$email_err" >&2
        fi
        die "没有读到已验证的主邮箱。到 GitHub 验证邮箱，或改用默认的 --email noreply。"
      fi
      git_email="$primary_email"
      email_source="primary"
      ;;
    *)
      git_email="$email_mode"
      email_source="custom"
      ;;
  esac
}

write_git_config() {
  local old_name old_email instead_key instead_value

  old_name="$(git config --global --get user.name || true)"
  old_email="$(git config --global --get user.email || true)"
  info "user.name: ${old_name:-（未设置）} -> ${git_name}"
  info "user.email: ${old_email:-（未设置）} -> ${git_email} (${email_source})"

  git config --global --unset-all user.name >/dev/null 2>&1 || true
  git config --global user.name "$git_name"
  git config --global --unset-all user.email >/dev/null 2>&1 || true
  git config --global user.email "$git_email"

  if ! git config --global --get init.defaultBranch >/dev/null 2>&1; then
    git config --global init.defaultBranch main
  fi

  info "让 gh 作为 ${host} 的 Git 凭据助手，并把 git 协议设为 ssh"
  gh auth setup-git --hostname "$host"
  gh config set git_protocol ssh --host "$host"

  instead_key="url.git@${host}:.insteadOf"
  instead_value="https://${host}/"
  if ! git config --global --get-all "$instead_key" 2>/dev/null | grep -Fxq "$instead_value"; then
    git config --global --add "$instead_key" "$instead_value"
  fi
  info "https://${host}/ 的远程地址会改走 git@${host}:"
}

erase_old_https_credential() {
  if [[ "$offline" -eq 1 ]]; then
    return 0
  fi
  if [[ "$(uname -s)" != "Darwin" ]]; then
    return 0
  fi
  if printf 'protocol=https\nhost=%s\n\n' "$host" | git credential-osxkeychain erase; then
    info "已从钥匙串移除 ${host} 的旧 HTTPS git 凭据"
  else
    warn "没能清掉旧的 HTTPS git 凭据。如果钥匙串里本来就没有，可以忽略。"
  fi
}

prepare_ssh_key() {
  local ssh_dir machine
  ssh_dir="${HOME}/.ssh"
  key="${ssh_dir}/id_ed25519_github_${login}"
  pub="${key}.pub"
  mkdir -p "$ssh_dir"
  chmod 700 "$ssh_dir"

  if [[ -f "$key" && ! -f "$pub" ]]; then
    die "找到私钥但缺少公钥: ${pub}"
  fi
  if [[ ! -f "$key" ]]; then
    info "生成 SSH 密钥 ${key}"
    ssh-keygen -t ed25519 -C "$git_email" -f "$key" -N "" -q
  else
    info "沿用已有 SSH 密钥 ${key}"
  fi
  chmod 600 "$key"
  chmod 644 "$pub"

  machine="$(scutil --get ComputerName 2>/dev/null || hostname -s 2>/dev/null || printf 'computer')"
  machine="${machine//$'\n'/}"
  key_title="${machine} ${login} $(date +%Y-%m-%d)"
}

upload_ssh_key() {
  local err
  err="${work}/ssh-key-add.err"
  if gh ssh-key add "$pub" --title "$key_title" --type authentication 2>"$err"; then
    info "公钥已上传到 GitHub"
    return 0
  fi
  if grep -qi "already in use" "$err" || grep -qi "already exists" "$err"; then
    info "这把公钥已经在 GitHub 账号上"
    return 0
  fi
  cat "$err" >&2
  die "上传 SSH 公钥失败"
}

write_ssh_config() {
  local config begin end stripped updated
  config="${HOME}/.ssh/config"
  begin="# BEGIN github-user-setup ${host}"
  end="# END github-user-setup ${host}"
  stripped="${work}/ssh-config-rest"
  updated="${work}/ssh-config-new"

  if [[ -f "$config" ]]; then
    awk -v b="$begin" -v e="$end" '
      $0 == b { skip = 1; next }
      $0 == e { skip = 0; next }
      skip != 1 { print }
    ' "$config" >"$stripped"
  else
    : >"$stripped"
  fi

  {
    printf '%s\n' "$begin"
    printf 'Host %s\n' "$host"
    printf '  HostName %s\n' "$host"
    printf '  User git\n'
    printf '  IdentityFile "%s"\n' "$key"
    printf '  IdentitiesOnly yes\n'
    printf '  AddKeysToAgent yes\n'
    if [[ "$(uname -s)" == "Darwin" ]]; then
      printf '  UseKeychain yes\n'
    fi
    printf '%s\n' "$end"
    printf '\n'
    cat "$stripped"
  } >"$updated"

  mv "$updated" "$config"
  chmod 600 "$config"
  info "已把 ${host} 的 SSH 配置写到 ${config} 顶部"
}

add_key_to_agent() {
  if [[ "$offline" -eq 1 ]]; then
    return 0
  fi
  if [[ "$(uname -s)" == "Darwin" ]]; then
    ssh-add --apple-use-keychain "$key" \
      || warn "ssh-add 没有成功。之后的 SSH 仍会使用 ${key}"
  else
    ssh-add "$key" || warn "ssh-add 没有成功。之后的 SSH 仍会使用 ${key}"
  fi
}

verify_ssh() {
  local out
  if [[ "$skip_verify" -eq 1 || "$offline" -eq 1 ]]; then
    info "跳过 ssh -T"
    return 0
  fi
  info "测试 SSH 登录 git@${host}"
  out="$(ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -T "git@${host}" 2>&1 || true)"
  printf '%s\n' "$out"
  if ! printf '%s\n' "$out" | grep -q "successfully authenticated"; then
    die "SSH 没有登录成功。上面是 ssh 的输出。"
  fi
  if ! printf '%s\n' "$out" | grep -F "Hi ${login}!"; then
    die "SSH 登录成功，但账号不是 ${login}。检查 ${HOME}/.ssh/config 里更早的 Host ${host}。"
  fi
  info "SSH 已确认是 ${login}"
}

print_summary() {
  cat <<EOF

完成。本机现在按这个 GitHub 账号使用 git 和 SSH。

  账号:     ${login}
  名字:     ${git_name}
  邮箱:     ${git_email}
  SSH 私钥: ${key}
  SSH 配置: ${HOME}/.ssh/config 顶部的 github-user-setup 块

仓库里如果单独写过 user.name 或 user.email，仍以仓库自己的配置为准:
  git config --show-origin --get user.name
  git config --show-origin --get user.email
EOF
}

login=""
profile_name=""
user_id=""
git_name=""
git_email=""
email_source=""
key=""
pub=""
key_title=""

ensure_auth
read_identity
write_git_config
erase_old_https_credential
prepare_ssh_key
upload_ssh_key
write_ssh_config
add_key_to_agent
verify_ssh
print_summary
