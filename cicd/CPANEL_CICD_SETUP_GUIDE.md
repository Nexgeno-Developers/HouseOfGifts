# House of Gifts Deployment Guide (GitHub Actions → cPanel over SSH)

Live site: `https://hog.nexgeno.cloud/` → `/home2/hognexgeno/public_html`
Repository: **https://github.com/Nexgeno-Developers/HouseOfGifts**
cPanel clone: `/home2/hognexgeno/repositories/HouseOfGifts`

Same setup as ArFashion (`artibraze_crm_project`), plus a guard against edits made directly on the server.
Every merge into `main` deploys automatically.

---

## How it works

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer
    participant GH as GitHub (main)
    participant GA as GitHub Actions
    participant REPO as cPanel clone (~/repositories/HouseOfGifts)
    participant LIVE as public_html (live site)

    Dev->>GH: Merge Pull Request into main
    GH->>GA: Trigger .github/workflows/deploy.yml
    GA->>GA: php -l on changed PHP files
    GA->>REPO: SSH in, deploy.sh --check (stop if live files were hand-edited)
    GA->>REPO: git fetch + reset --hard origin/main
    GA->>REPO: bash cicd/deploy.sh
    REPO->>LIVE: rsync (skips config, uploads, media, vendor, .htaccess)
    REPO->>LIVE: Clears application/cache
```

| Copied to `public_html` on deploy | Never touched |
|---|---|
| Every file tracked in git | `application/config/app-config.php`, `.htaccess*`, `application/vendor/` |
| | `uploads/`, `modules/*/uploads/`, `media/`, `temp/`, `application/logs/`, `application/cache/` |
| | Files that exist only on the server (rsync never deletes) |

**Edits made on the server stop the deploy.** Before each deploy, `deploy.sh --check` compares `public_html` with the last deployed commit. If any file differs, the deploy aborts and lists the files. A daily run (09:00 IST) does the same check, and GitHub emails the team when it fails.
To overwrite those edits anyway: Actions → **Deploy to cPanel Production** → **Run workflow** → tick **force**.

---

## One-time setup

### Step 1: Bring server-only edits into git (no code loss)
`public_html` currently runs commit `977f3ba` plus edits made directly on the server. Capture them before the first automatic deploy:

1. cPanel → **File Manager** → select `public_html` → **Compress** (zip) → download. Extract it locally, e.g. to `C:\prod-hog\public_html`.
2. In the local repo (Git Bash):
   ```bash
   git fetch origin && git checkout main && git pull
   bash cicd/compare-prod.sh /c/prod-hog/public_html
   ```
   This builds a branch `prod-snapshot` (= `977f3ba` + everything changed on the server) and prints:
   - **Real changes**: files edited, added or missing on prod
   - **Line-ending-only differences**: left out of the snapshot automatically
   - **PHP files that exist only on prod**: check each one. An unknown PHP file can be a web shell.
3. Review and merge:
   ```bash
   git difftool -d 977f3ba prod-snapshot          # side-by-side in WinMerge
   git checkout -b chore/sync-prod-hotfixes main
   git merge prod-snapshot                        # fix conflicts with the newer main commits, if any
   ```
   Drop anything that shouldn't be kept (debug files, backups). Push the branch, open a PR, and test locally before merging.
4. Don't merge the PR until Step 6. The first deploy should go out after the clone is in place.

### Step 2: Create the cPanel clone in ~/repositories
Today the repo is cloned directly into `public_html`. Move git out of the web root, as on ArFashion:

1. cPanel → **Git™ Version Control** → **Create**:
   - Clone URL: `https://github.com/Nexgeno-Developers/HouseOfGifts.git`
   - Repository Path: `repositories/HouseOfGifts`
   - Name: `HouseOfGifts`
2. On the old `public_html` entry: **Manage → Remove** (removes it from cPanel only; the files stay).
3. cPanel → **Terminal**:
   ```bash
   mv ~/public_html/.git ~/hog_public_html_git_backup   # site keeps running; git now lives in ~/repositories
   cd ~/repositories/HouseOfGifts && git fetch origin && git status
   ```

### Step 3: Create an SSH key for GitHub Actions
```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -t ed25519 -f ~/.ssh/github_actions -N "" -C "github-actions-hog"
cat ~/.ssh/github_actions.pub >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
cat ~/.ssh/github_actions        # copy ALL of this, including the BEGIN/END lines
```
If ed25519 is rejected, use `-t rsa -b 4096`.

### Step 4: SSH host and port
- Host: `shared122.accountservergroup.com`
- Port: from cPanel → **SSH Access** (same server as ArFashion, so use the same port)
- User: `hognexgeno`

### Step 5: Add GitHub secrets
GitHub → repo → **Settings → Secrets and variables → Actions → New repository secret**:

| Secret | Value |
|---|---|
| `CPANEL_SSH_HOST` | `shared122.accountservergroup.com` |
| `CPANEL_SSH_PORT` | the port from Step 4 (omit if 22) |
| `CPANEL_SSH_USER` | `hognexgeno` |
| `CPANEL_SSH_KEY` | the private key from Step 3 |
| `CPANEL_SSH_PASSPHRASE` | only if the key has a passphrase |
| `CPANEL_REPO_PATH` | optional, defaults to `/home2/hognexgeno/repositories/HouseOfGifts` |

### Step 6: First run
1. Merge the `chore/sync-prod-hotfixes` PR (and the PR adding this `cicd/` folder) into `main`.
   If the automatic run stops at the drift check, that's expected: live is still on the old commit.
2. If it stopped: GitHub → **Actions** → **Deploy to cPanel Production** → **Run workflow** on `main` with **force** ticked.
   Live gets the newer `main` commits plus the server edits you merged in Step 1.
3. Open the site, log in, check OpsDesk and inventory.
4. Delete the private key from the server: `rm ~/.ssh/github_actions` (keep the `.pub` and `authorized_keys`).

From then on, plain merges deploy without **force**.

---

## Every deployment (daily workflow)

1. Work on a branch locally:
   ```
   git checkout -b feature/my-change
   # edit, commit
   git push -u origin feature/my-change
   ```
2. On GitHub: open a **Pull Request**. The PHP syntax check runs on it. **Merge** into `main`.
3. Watch the **Actions** tab. When it turns green, hard-refresh the site (Ctrl+F5).

Enable the local guard that blocks direct pushes to `main` (once per clone):
```
git config core.hooksPath cicd/githooks
```

### Urgent fix on the server?
Avoid it. If unavoidable, commit the same change to git right away. Otherwise the next deploy (and the daily check) will fail and list the file.

### Manual fallback
If Actions is down or SSH breaks: cPanel → **Git™ Version Control** → **Manage** → **Pull or Deploy** → **Update from Remote**, then **Deploy HEAD Commit**. It runs the same `cicd/deploy.sh` (without the drift check).

---

## Files

| File | Purpose |
|---|---|
| `.github/workflows/deploy.yml` | Lint on PRs, auto-deploy on push to `main`, daily drift check, manual run with **force**. |
| `cicd/deploy.sh` | The deploy (rsync into `public_html`, clear cache). `--check` lists hand-edited live files. |
| `cicd/compare-prod.sh` | Local tool: turns a downloaded copy of `public_html` into a `prod-snapshot` branch for review. |
| `.cpanel.yml` | Lets cPanel's **Deploy HEAD Commit** button run `cicd/deploy.sh`. |
| `cicd/githooks/pre-push` | Blocks direct pushes to `main`. |

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Live files edited on the server` | Someone changed code on the server. Copy the edit into git (or re-run with **force** to discard it). |
| `Connection timed out` | Wrong port, or the host blocks outside SSH. Check `CPANEL_SSH_PORT` / ask the host. |
| `Permission denied (publickey)` | The key isn't in `~/.ssh/authorized_keys`, or the secret is missing lines. Paste the whole key again. |
| `cd: ... No such file or directory` | The clone path differs. Set `CPANEL_REPO_PATH`. |
| `test -f .../index.php` fails | `DEPLOYPATH` in `cicd/deploy.sh` is wrong. |
| PHP syntax check fails | The PR has a PHP parse error. Run `php -l <file>` locally. |
