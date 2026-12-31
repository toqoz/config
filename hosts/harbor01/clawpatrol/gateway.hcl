# Claw Patrol policy on harbor01. Every value here is public: tokens live in the
# gateway's own database, and placeholders select a credential within each profile.
#
# Account N is the Nth distinct user in ~/.config/nix-contexts (git.sops.yaml),
# as counted by home/github-gateway/gh.sh.
#
# Each machine has its own endpoint, credentials, and profile, because a rule can
# only be scoped by endpoint and credentials are what tie a profile to one. The
# profile is chosen when the owner approves `clawpatrol join`, and the tunnel's
# key identifies the machine afterwards.
#
# forge01: agents have an account of their own there, so changes to what forge01
#   and remilis deploy as root wait for the owner.
# remilis: agents run as the owner, who pushes to main from there all the time.
# Both: repository settings, access, and secrets wait for the owner.

gateway {
  state_dir        = "/var/lib/clawpatrol"
  dashboard_listen = "127.0.0.1:8080" # published by the Tailscale Service
  public_url       = "https://clawpatrol.tail99f21.ts.net"
  telemetry        = false

  # Captured bodies may hold private code.
  actions_keep = "72h"
  session_keep = "72h"
  limits {
    body_storage = "1KiB"
    # A push larger than this is denied, because the rules cannot read it.
    body_buffer  = "16MiB"
  }

  wireguard {
    subnet_cidr = "10.55.0.0/24"
    # Machines tunnel to the host itself, because the Service carries TCP only.
    # Without this they would be told to use the host of public_url.
    endpoint    = "harbor01.tail99f21.ts.net:51820"
  }
}

defaults {
  unknown_host = "passthrough"
}

# No fallback GitHub credential in the profiles below: a request without a placeholder
# stays anonymous instead of going out as whichever account comes first.
#
# A machine that joins without naming a profile gets the first one, so the
# strictest comes first.

# ── forge01 ──────────────────────────────────────────────────────────

endpoint "https" "forge01" {
  hosts = [
    "api.github.com",
    "github.com",
    "raw.githubusercontent.com",
    "uploads.github.com",
  ]
}

credential "github_oauth" "forge01-0" { endpoint = https.forge01 }
credential "github_oauth" "forge01-1" { endpoint = https.forge01 }

endpoint "https" "claude-code" { hosts = ["api.anthropic.com"] }
endpoint "https" "codex" { hosts = ["chatgpt.com"] }

credential "anthropic_oauth_subscription" "claude-code" { endpoint = https.claude-code }
credential "openai_codex_oauth" "codex" { endpoint = https.codex }

profile "forge01" {
  credentials = [
    anthropic_oauth_subscription.claude-code,
    openai_codex_oauth.codex,
    { placeholder = "PH_github_0", credential = github_oauth.forge01-0 },
    { placeholder = "PH_github_1", credential = github_oauth.forge01-1 },
  ]
}

rule "claude-code-requires-placeholder" {
  endpoint  = https.claude-code
  condition = "!('Authorization' in http.headers) || http.headers['Authorization'] != ['Bearer PH_claude_subscription']"
  verdict   = "deny"
  reason    = "Use gateway-agent to select the subscription credential."
}

rule "codex-requires-placeholder" {
  endpoint  = https.codex
  condition = "!('Authorization' in http.headers) || http.headers['Authorization'] != ['Bearer PH_codex_subscription']"
  verdict   = "deny"
  reason    = "Use gateway-agent to select the subscription credential."
}

# ── remilis ──────────────────────────────────────────────────────────

endpoint "https" "remilis" {
  hosts = [
    "api.github.com",
    "github.com",
    "raw.githubusercontent.com",
    "uploads.github.com",
  ]
}

credential "github_oauth" "remilis-0" { endpoint = https.remilis }
credential "github_oauth" "remilis-1" { endpoint = https.remilis }

profile "remilis" {
  credentials = [
    { placeholder = "PH_github_0", credential = github_oauth.remilis-0 },
    { placeholder = "PH_github_1", credential = github_oauth.remilis-1 },
  ]
}

# The request stays open until the owner decides, then goes out or gets a 403.
# Approving one whose client has already given up still sends it.
approver "human_approver" "owner" {
  channel = "" # dashboard only
  timeout = 300
}

# Claw Patrol picks between matching rules of equal priority at random. Denials
# therefore come first, and overlapping approvals have an order as well.

# ── forge01: toqoz/config main ───────────────────────────────────────

rule "config-main-push" {
  endpoint  = https.forge01
  condition = <<-CEL
    http.method == 'POST'
    && http.path.matches(r'(?i)^/+toqoz/config(\.git)?/git-receive-pack$')
    && !('Content-Encoding' in http.headers)
    && http.body.contains('refs/heads/main')
  CEL
  approve   = [human_approver.owner]
  reason    = "Changing toqoz/config main needs the owner's approval in the dashboard."
}

rule "config-push-encoded" {
  endpoint  = https.forge01
  priority  = 20
  condition = <<-CEL
    http.method == 'POST'
    && http.path.matches(r'(?i)^/+toqoz/config(\.git)?/git-receive-pack$')
    && 'Content-Encoding' in http.headers
  CEL
  verdict   = "deny"
  reason    = "Push to toqoz/config without compressing the request, so that the branch can be read."
}

# An allowlist, because a branch can move through many REST paths.
rule "config-api-writes" {
  endpoint  = https.forge01
  condition = <<-CEL
    !(http.method in ['GET', 'HEAD'])
    && http.path.matches(r'(?i)^/+repos/toqoz/config(/|$)')
    && !http.path.matches(r'(?i)^/+repos/toqoz/config/(issues(/.*)?|labels(/.*)?|pulls(/[0-9]+(/(comments|reviews|requested_reviewers)(/.*)?)?|/comments/.*)?)$')
  CEL
  approve   = [human_approver.owner]
  reason    = "Writes to toqoz/config other than pull requests, issues, and comments need the owner's approval in the dashboard."
}

# A merge names its pull request by node ID alone. The ID starts with the
# repository's numeric ID (417327441), so the prefix below covers every pull
# request of toqoz/config. Older IDs do not carry it, so they are treated alike.
rule "config-merge" {
  endpoint  = https.forge01
  priority  = 10
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'^mutation PullRequest(Auto)?Merge\(\$input:(EnablePullRequestAutoMerge|MergePullRequest)Input!\)\{(enablePullRequestAutoMerge|mergePullRequest)\(input: \$input\)\{clientMutationId\}\}$')
    && (http.body_json.variables.input.pullRequestId.startsWith('PR_kwDOGN_pUc')
        || !http.body_json.variables.input.pullRequestId.startsWith('PR_kwDO'))
  CEL
  approve   = [human_approver.owner]
  reason    = "Merging in toqoz/config needs the owner's approval in the dashboard."
}

# The rule above reads the ID from the variables, so a merge written any other
# way could hide it. gh pr merge always sends the accepted form.
rule "merge-form" {
  endpoint  = https.forge01
  priority  = 20
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'\b(mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest)\b')
    && !http.body_json.query.matches(r'^mutation PullRequest(Auto)?Merge\(\$input:(EnablePullRequestAutoMerge|MergePullRequest)Input!\)\{(enablePullRequestAutoMerge|mergePullRequest)\(input: \$input\)\{clientMutationId\}\}$')
  CEL
  verdict   = "deny"
  reason    = "Merge with gh pr merge; other GraphQL merge requests are refused."
}

# Without a branch name in a readable place, main cannot be told apart.
rule "graphql-branch" {
  endpoint  = https.forge01
  priority  = 20
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'\b(updateRefs?|deleteRef|createCommitOnBranch|mergeBranch)\b')
  CEL
  verdict   = "deny"
  reason    = "Move branches with git push."
}

# ── every machine: repository settings ───────────────────────────────

rule "graphql-settings" {
  endpoints = [https.forge01, https.remilis]
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'\b(updateRepository|archiveRepository|unarchiveRepository|(create|update|delete)(BranchProtectionRule|RepositoryRuleset|Environment|DeployKey)|addCollaborator|removeCollaborator)\b')
  CEL
  approve   = [human_approver.owner]
  reason    = "Repository settings need the owner's approval in the dashboard."
}

rule "repository-settings" {
  endpoints = [https.forge01, https.remilis]
  priority  = 5
  condition = <<-CEL
    !(http.method in ['GET', 'HEAD'])
    && http.path.matches(r'(?i)^/+repos/[^/]+/[^/]+/*($|(transfer|collaborators|invitations|keys|hooks|rulesets|environments|actions/(permissions|secrets|runners|oidc)|dependabot/secrets|codespaces/secrets)(/|$)|branches/.+/(protection|rename)(/|$))')
  CEL
  approve   = [human_approver.owner]
  reason    = "Repository settings, access, and secrets need the owner's approval in the dashboard."
}

# /repositories/<id> is an alias of /repos/<owner>/<name> that names no owner.
rule "numeric-repository-writes" {
  endpoints = [https.forge01, https.remilis]
  priority  = 20
  condition = <<-CEL
    !(http.method in ['GET', 'HEAD'])
    && http.path.matches(r'(?i)^/+repositories/')
  CEL
  verdict   = "deny"
  reason    = "Use /repos/OWNER/REPO for writes."
}
