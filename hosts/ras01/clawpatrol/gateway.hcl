# Claw Patrol policy for ras01. Every value here is public: tokens live in the
# gateway's own database, and the placeholders only name an identity.
#
# Identity N is ~/.config/nix-contexts/N (git.sops.yaml), so home/github-gateway
# picks a placeholder without this file knowing any organization.
#
# The rules keep agents that share the owner's GitHub accounts from changing
# this repository's main, which forge01 deploys as root, and from changing who
# controls a repository. Everything else stays allowed.

gateway {
  state_dir        = "/var/lib/clawpatrol"
  dashboard_listen = "0.0.0.0:8080" # the firewall opens it on the tailnet only
  public_url       = "http://ras01.tail99f21.ts.net:8080"
  telemetry        = false

  # The SD card has a write budget, and captured bodies may hold private code.
  actions_keep = "72h"
  session_keep = "72h"
  limits {
    body_storage = "1KiB"
  }

  wireguard {
    subnet_cidr = "10.55.0.0/24"
  }
}

defaults {
  unknown_host = "passthrough"
}

endpoint "https" "github" {
  hosts = [
    "api.github.com",
    "github.com",
    "raw.githubusercontent.com",
    "uploads.github.com",
  ]
}

credential "github_oauth" "github-0" { endpoint = https.github }
credential "github_oauth" "github-1" { endpoint = https.github }
credential "github_oauth" "github-2" { endpoint = https.github }
credential "github_oauth" "github-3" { endpoint = https.github }

# No fallback credential: a request without a placeholder stays anonymous
# instead of going out as whichever account comes first.
profile "agents" {
  credentials = [
    { placeholder = "PH_github_0", credential = github_oauth.github-0 },
    { placeholder = "PH_github_1", credential = github_oauth.github-1 },
    { placeholder = "PH_github_2", credential = github_oauth.github-2 },
    { placeholder = "PH_github_3", credential = github_oauth.github-3 },
  ]
}

# ── toqoz/config main ────────────────────────────────────────────────

rule "config-main-push" {
  endpoint  = https.github
  condition = <<-CEL
    http.method == 'POST'
    && http.path.matches(r'(?i)^/+toqoz/config(\.git)?/git-receive-pack$')
    && ('Content-Encoding' in http.headers || http.body.contains('refs/heads/main'))
  CEL
  verdict   = "deny"
  reason    = "toqoz/config main is changed by the owner only. Push a branch and open a pull request."
}

# An allowlist, because a branch can move through many REST paths.
rule "config-api-writes" {
  endpoint  = https.github
  condition = <<-CEL
    !(http.method in ['GET', 'HEAD'])
    && http.path.matches(r'(?i)^/+repos/toqoz/config(/|$)')
    && !http.path.matches(r'(?i)^/+repos/toqoz/config/(issues(/.*)?|labels(/.*)?|pulls(/[0-9]+(/(comments|reviews|requested_reviewers)(/.*)?)?|/comments/.*)?)$')
  CEL
  verdict   = "deny"
  reason    = "Only pull requests, issues, and comments may be written in toqoz/config from here. The owner merges."
}

# A merge names its pull request by node ID alone. The ID starts with the
# repository's numeric ID (417327441), so the prefix below covers every pull
# request of toqoz/config. Older IDs do not carry it and are refused outright.
rule "config-merge" {
  endpoint  = https.github
  priority  = 10
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'^mutation PullRequest(Auto)?Merge\(\$input:(EnablePullRequestAutoMerge|MergePullRequest)Input!\)\{(enablePullRequestAutoMerge|mergePullRequest)\(input: \$input\)\{clientMutationId\}\}$')
    && (http.body_json.variables.input.pullRequestId.startsWith('PR_kwDOGN_pUc')
        || !http.body_json.variables.input.pullRequestId.startsWith('PR_kwDO'))
  CEL
  verdict   = "deny"
  reason    = "Pull requests in toqoz/config are merged by the owner."
}

# The rule above reads the ID from the variables, so a merge written any other
# way could hide it. gh pr merge always sends the accepted form.
rule "merge-form" {
  endpoint  = https.github
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'\b(mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest)\b')
    && !http.body_json.query.matches(r'^mutation PullRequest(Auto)?Merge\(\$input:(EnablePullRequestAutoMerge|MergePullRequest)Input!\)\{(enablePullRequestAutoMerge|mergePullRequest)\(input: \$input\)\{clientMutationId\}\}$')
  CEL
  verdict   = "deny"
  reason    = "Merge with gh pr merge; other GraphQL merge requests are refused."
}

# ── every repository ─────────────────────────────────────────────────

rule "graphql-branch-and-settings" {
  endpoint  = https.github
  condition = <<-CEL
    http.path.matches(r'(?i)^/+graphql/*$')
    && http.method == 'POST'
    && http.body_json.query.matches(r'\b(updateRefs?|deleteRef|createCommitOnBranch|mergeBranch|updateRepository|archiveRepository|unarchiveRepository|(create|update|delete)(BranchProtectionRule|RepositoryRuleset|Environment|DeployKey)|addCollaborator|removeCollaborator)\b')
  CEL
  verdict   = "deny"
  reason    = "Branches move with git push, and repository settings are changed by the owner."
}

rule "repository-settings" {
  endpoint  = https.github
  condition = <<-CEL
    !(http.method in ['GET', 'HEAD'])
    && http.path.matches(r'(?i)^/+repos/[^/]+/[^/]+/*($|(transfer|collaborators|invitations|keys|hooks|rulesets|environments|actions/(permissions|secrets|runners|oidc)|dependabot/secrets|codespaces/secrets)(/|$)|branches/.+/(protection|rename)(/|$))')
  CEL
  verdict   = "deny"
  reason    = "Repository settings, access, and secrets are changed by the owner."
}

# /repositories/<id> is an alias of /repos/<owner>/<name> that names no owner.
rule "numeric-repository-writes" {
  endpoint  = https.github
  condition = <<-CEL
    !(http.method in ['GET', 'HEAD'])
    && http.path.matches(r'(?i)^/+repositories/')
  CEL
  verdict   = "deny"
  reason    = "Use /repos/OWNER/REPO for writes."
}
