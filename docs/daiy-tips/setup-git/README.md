# 把本机切到一个新的 GitHub 用户

新账号已经建好，但这台机器上的 `gh`、全局 `user.name` / `user.email`、SSH 密钥还是旧的，或者根本没配过。按下面做完之后，这台机器上的 GitHub 操作都走这个新账号。

登录是唯一需要你动手的步骤。登录成功后，脚本会继续把本机配置写完。浏览器授权如果卡在交换 token，可以改成粘贴 personal access token。

## 脚本会写成什么样

假设登录的是 `octocat`，用户 ID 是 `1`：

| 位置 | 结果 |
| --- | --- |
| `gh` 当前账号 | `octocat` |
| `git config --global user.name` | GitHub 资料里的名字；资料没写名字时用 `octocat` |
| `git config --global user.email` | `1+octocat@users.noreply.github.com` |
| `gh` 的 git 协议 | `ssh` |
| HTTPS 凭据 | `gh` 充当 `github.com` 的凭据助手 |
| `https://github.com/...` | 自动改走 `git@github.com:...` |
| SSH 私钥 | `~/.ssh/id_ed25519_github_octocat` |
| `~/.ssh/config` | 文件顶部指定这把密钥，并且 `IdentitiesOnly yes`，避免再拿出旧密钥 |

新账号通常开着 “Keep my email addresses private”。用上面的 noreply 地址，提交会计到这个账号，也不会因为真实邮箱被拦截而推不上去。想改用 GitHub 上的主邮箱时，加 `--email primary`。

脚本不会删除磁盘上的旧 SSH 私钥，也不会到 GitHub 网站上撤销旧账号的授权。旧的 OAuth token 还在旧账号里有效，直到你到旧账号的 [Authorized OAuth Apps](https://github.com/settings/applications) 里撤销 GitHub CLI。

某个仓库自己写过 `user.name` 或 `user.email` 时，那个仓库仍用自己的配置。全局配置管的是没有单独写过的仓库。

## 一次性跑完

在仓库根目录：

```bash
bash docs/daiy-tips/setup-git/setup-github-user.sh --switch
```

`--switch` 会先登出本机上 `github.com` 的 gh 账号，再打开浏览器。用新账号完成网页授权。终端里如果出现提问，直接回车。

授权结束后脚本会自己做完这些事：

1. 读取这个账号的用户名、名字和数字 ID
2. 写入全局 `user.name` 和 `user.email`
3. 执行 `gh auth setup-git`，并把 gh 的 git 协议设为 `ssh`
4. 让 `https://github.com/` 走 SSH
5. 从 macOS 钥匙串里去掉 `github.com` 的旧 HTTPS git 凭据
6. 生成 `~/.ssh/id_ed25519_github_<用户名>`（已有这把密钥就继续用）
7. 把公钥上传到这个 GitHub 账号
8. 把对应的 `Host github.com` 写到 `~/.ssh/config` 最上面
9. 用 `ssh-add --apple-use-keychain` 交给钥匙串
10. 跑 `ssh -T git@github.com`，确认问候语里的用户名就是刚登录的账号

再跑一次是安全的：同一把密钥不会重新生成，GitHub 上已有的公钥会跳过，git 配置会更新成当前账号。

## 浏览器换 token 超时

报错里出现 `https://github.com/login/oauth/access_token` 和 `operation timed out` 时，网页授权已经走完，但本机没能从 GitHub 换回登录 token。这时改用 personal access token，本机不再访问那个地址。

```bash
bash docs/daiy-tips/setup-git/setup-github-user.sh --switch --token
```

用 classic token。页面上如果先看到 fine-grained，点 **Generate new token (classic)**。生成后粘贴到终端，输入时不会显示。token 只交给本机的 `gh`，写进钥匙串，不会出现在命令参数里。

https://github.com/settings/tokens/new?scopes=repo,read:org,gist,admin:public_key,user:email&description=git-setup

确认勾选 `repo`、`read:org`、`gist`、`admin:public_key`、`user:email`。`admin:public_key` 用来上传 SSH 公钥。

没加 `--token` 时，如果浏览器登录失败，并且当前是在终端里跑脚本，脚本也会问你要不要改粘贴 token。直接回车就是改用 token。

## 三种登录情况

当前 gh token 失效，或者本机登录的还是旧账号，要换成新账号：

```bash
bash docs/daiy-tips/setup-git/setup-github-user.sh --switch
```

gh 已经是要配置的那个账号，只是 git 和 SSH 还没对齐：

```bash
bash docs/daiy-tips/setup-git/setup-github-user.sh
```

两个 GitHub 账号都要留在 gh 里：先正常 `gh auth login`，用 `gh auth switch` 选中要配置的那个，再执行不带 `--switch` 的脚本。`--switch` 会把这个主机上已记住的 gh 账号从本机删掉。

常用参数：

```bash
# 使用 GitHub 主邮箱，而不是 noreply
bash docs/daiy-tips/setup-git/setup-github-user.sh --switch --email primary

# 指定名字和邮箱
bash docs/daiy-tips/setup-git/setup-github-user.sh --switch \
  --name "Ada Lovelace" \
  --email "ada@example.com"

# 配完后自己检查 SSH
bash docs/daiy-tips/setup-git/setup-github-user.sh --switch --skip-verify
```

密钥没有口令，这样登录后可以一次做完。以后要加口令：

```bash
ssh-keygen -p -f ~/.ssh/id_ed25519_github_<用户名>
```

## 一步一步手动做

和脚本是同一套顺序。把 `LOGIN`、名字和邮箱换成你的。

1. 安装 GitHub CLI（已安装可跳过）：

   ```bash
   brew install gh
   ```

2. 如果本机还记着旧账号，先只从本机登出。这不会撤销网站上的授权：

   ```bash
   gh auth status
   gh auth logout --hostname github.com --user 旧用户名
   ```

3. 用浏览器登录。`--skip-ssh-key` 是为了后面自己生成一把带用户名的密钥，而不是让 gh 挑一把已经存在的旧密钥：

   ```bash
   gh auth login \
     --hostname github.com \
     --git-protocol ssh \
     --web \
     --skip-ssh-key \
     --scopes "user:email,admin:public_key"
   ```

   终端会给出一次性验证码。在浏览器里登录新账号，输入验证码，并同意授权。

   如果这一步报 `Post "https://github.com/login/oauth/access_token"` 超时，改用上面的 classic token，再执行：

   ```bash
   gh auth login --hostname github.com --with-token
   gh config set git_protocol ssh --host github.com
   ```

   提示 `Paste your authentication token` 时粘贴，回车。输入会显示在屏幕上；用脚本的 `--token` 则不会回显。

4. 确认登录的是新账号，并记下数字 ID：

   ```bash
   gh auth status
   gh api user --jq '{login:.login,name:.name,id:.id}'
   ```

5. 写入 git 身份。`ID` 用上一步的数字 ID。noreply 地址的格式是 `ID+LOGIN@users.noreply.github.com`：

   ```bash
   git config --global user.name "资料里的名字或 LOGIN"
   git config --global user.email "ID+LOGIN@users.noreply.github.com"
   git config --global init.defaultBranch main
   gh auth setup-git --hostname github.com
   gh config set git_protocol ssh --host github.com
   git config --global url."git@github.com:".insteadOf "https://github.com/"
   ```

6. 清掉钥匙串里旧账号留下的 GitHub HTTPS 凭据。不清的话，个别仍走 HTTPS 的仓库会继续用旧账号：

   ```bash
   printf 'protocol=https\nhost=github.com\n\n' | git credential-osxkeychain erase
   ```

7. 生成只给这个账号用的密钥。文件名里带用户名，旧密钥可以留在磁盘上：

   ```bash
   ssh-keygen -t ed25519 \
     -C "ID+LOGIN@users.noreply.github.com" \
     -f ~/.ssh/id_ed25519_github_LOGIN \
     -N ""
   gh ssh-key add ~/.ssh/id_ed25519_github_LOGIN.pub \
     --title "$(scutil --get ComputerName) LOGIN $(date +%Y-%m-%d)"
   ```

8. 把下面这块放在 `~/.ssh/config` **最上面**。SSH 使用第一段匹配的 `Host`，放在旧的 `Host github.com` 前面才会生效。`IdentitiesOnly yes` 让它只出示这一把密钥：

   ```sshconfig
   # BEGIN github-user-setup github.com
   Host github.com
     HostName github.com
     User git
     IdentityFile ~/.ssh/id_ed25519_github_LOGIN
     IdentitiesOnly yes
     AddKeysToAgent yes
     UseKeychain yes
   # END github-user-setup github.com
   ```

   `IdentityFile` 写成脚本使用的绝对路径也行。然后：

   ```bash
   chmod 700 ~/.ssh
   chmod 600 ~/.ssh/config ~/.ssh/id_ed25519_github_LOGIN
   chmod 644 ~/.ssh/id_ed25519_github_LOGIN.pub
   ssh-add --apple-use-keychain ~/.ssh/id_ed25519_github_LOGIN
   ```

9. 确认账号和 SSH：

   ```bash
   gh auth status
   git config --global --get user.name
   git config --global --get user.email
   ssh -T git@github.com
   ```

   SSH 成功时退出码仍是 1。看这句就够了：`Hi LOGIN! You've successfully authenticated`。

## 跑完怎么确认

```bash
gh auth status
git config --show-origin --get user.name
git config --show-origin --get user.email
ssh -T git@github.com
gh ssh-key list
```

`git config --show-origin` 的来源应是 `~/.gitconfig`。如果来源是某个仓库里的 `.git/config`，那个仓库还在用自己的身份。

再在一个测试仓库里看即将使用的身份：

```bash
git init /tmp/github-identity-check
git -C /tmp/github-identity-check commit --allow-empty -m "identity check" --dry-run
```

## 和预期不一致时

问候语还是旧用户名：`~/.ssh/config` 里有另一段更靠前的 `Host github.com`，或者 ssh-agent 里还留着旧密钥。脚本管理的块在标记 `BEGIN github-user-setup github.com` 和 `END github-user-setup github.com` 之间，并且写在文件顶部。

提交作者还是旧邮箱：对那个仓库执行 `git config --show-origin --get user.email`。来源不是 `~/.gitconfig` 时，改的是仓库配置，不是这次的全局配置。

`gh auth status` 报 token 无效：再跑一次带 `--switch` 的脚本。浏览器交换 token 超时就加上 `--token`。

`ssh` 报 `Permission denied (publickey)`：到 GitHub 的 SSH keys 页面看公钥是否上传成功，然后执行 `ssh -vT git@github.com`，确认它读的是 `id_ed25519_github_<用户名>`。

推送被拒绝，提示邮箱隐私：全局邮箱需要是 `ID+用户名@users.noreply.github.com`。重新执行脚本，不要加 `--email primary`。

## 撤销本机这次改动

```bash
git config --global --unset-all user.name
git config --global --unset-all user.email
git config --global --unset-all url.git@github.com:.insteadOf
```

删掉 `~/.ssh/config` 里两个 `github-user-setup` 标记之间的块，包括标记本身。私钥可以留着。GitHub 网站上的那把公钥在 Settings → SSH and GPG keys 里删除。

`gh auth setup-git` 写进 `~/.gitconfig` 的 `credential` 段如果也不再需要，删掉 `https://github.com` 那一组 `helper`。
