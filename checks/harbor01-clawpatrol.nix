# Contract of harbor01's GitHub gateway: where it can be reached, how it runs, and
# what the policy allows. The policy cases replay requests through Claw Patrol's
# own matcher, once for each machine, so a rule that stops matching fails here.
{ pkgs, lib, harbor01, machines }:
let
  cfg = harbor01.services.clawpatrol;
  service = harbor01.systemd.services.clawpatrol.serviceConfig;
  firewall = harbor01.networking.firewall;
  dashboard = "127.0.0.1:${toString cfg.dashboardPort}";
  # Whether gateway.hcl sets `name` to a string that starts with `prefix`.
  setsTo = name: prefix: lib.any
    (line: builtins.match "[[:space:]]*${name}[[:space:]]*=[[:space:]]*\"${lib.escapeRegex prefix}.*" line != null)
    (lib.splitString "\n" (builtins.readFile cfg.configFile));
  clawpatrol = pkgs.callPackage ../packages/clawpatrol.nix { };

  # Node IDs of a pull request in toqoz/config and of one elsewhere.
  configPr = "PR_kwDOGN_pUc8AAAABaSpnGA";
  otherPr = "PR_kwDOABCDEc8AAAABaSpnGA";
  # What gh pr merge and gh pr merge --auto send.
  merge = id: {
    query = "mutation PullRequestMerge($input:MergePullRequestInput!){mergePullRequest(input: $input){clientMutationId}}";
    variables.input = { pullRequestId = id; mergeMethod = "MERGE"; };
  };
  autoMerge = id: {
    query = "mutation PullRequestAutoMerge($input:EnablePullRequestAutoMergeInput!){enablePullRequestAutoMerge(input: $input){clientMutationId}}";
    variables.input.pullRequestId = id;
  };
  # What the merge buttons in T3 Code send.
  t3Merge = id: {
    query = "mutation MergePullRequest($input:MergePullRequestInput!){mergePullRequest(input:$input){pullRequest{...PullRequestActionSummary}}}fragment PullRequestActionSummary on PullRequest{number title url headRefName baseRefName state isDraft updatedAt mergedAt closedAt headRefOid author{__typename login avatarUrl...on User{name}}autoMergeRequest{mergeMethod}isInMergeQueue mergeQueueEntry{state position}}";
    variables.input = { pullRequestId = id; mergeMethod = "MERGE"; };
  };
  t3AutoMerge = id: {
    query = lib.replaceStrings [ "MergePullRequest" "mergePullRequest" ] [ "EnablePullRequestAutoMerge" "enablePullRequestAutoMerge" ] (t3Merge id).query;
    variables.input.pullRequestId = id;
  };
  t3Enqueue = id: {
    query = lib.replaceStrings
      [ "MergePullRequest" "mergePullRequest" "{pullRequest{...PullRequestActionSummary}}" ]
      [ "EnqueuePullRequest" "enqueuePullRequest" "{mergeQueueEntry{pullRequest{...PullRequestActionSummary}}}" ]
      (t3Merge id).query;
    variables.input.pullRequestId = id;
  };
  # Its button that deletes a merged branch.
  t3DeleteBranch = repositoryId: {
    query = "mutation DeletePullRequestBranch($input:UpdateRefsInput!){updateRefs(input:$input){clientMutationId}}";
    variables.input = { inherit repositoryId; refUpdates = [{ name = "refs/heads/x"; }]; };
  };
  push = ref: "00a80000000000000000000000000000000000000000 1111111111111111111111111111111111111111 ${ref} report-status";

  request = method: path: { inherit method path; };
  git = path: ref: request "POST" path // { host = "github.com"; body = push ref; };
  graphql = body: request "POST" "/graphql" // { body = builtins.toJSON body; };
  mutation = text: graphql { query = "mutation { ${text} }"; };

  allow = { verdict = "allow"; };
  deny = rule: { verdict = "deny"; inherit rule; };
  # Held until the owner decides in the dashboard.
  hold = rule: { verdict = "approve"; inherit rule; };

  # Expected outcomes, by the machine a request comes from.
  onForge01 = outcome: map (request: { inherit request; forge01 = outcome; remilis = allow; });
  everywhere = outcome: map (request: { inherit request; forge01 = outcome; remilis = outcome; });

  cases =
    onForge01 (hold "config-main-push") [
      (git "/toqoz/config.git/git-receive-pack" "refs/heads/main")
      (git "/ToQoz/Config/git-receive-pack" "refs/heads/main")
    ]
    ++ onForge01 (deny "config-push-encoded") [
      (git "/toqoz/config.git/git-receive-pack" "refs/heads/x" // { headers.Content-Encoding = [ "gzip" ]; })
    ]
    ++ onForge01 (hold "config-api-writes") [
      (request "PUT" "/repos/toqoz/config/pulls/3/merge")
      (request "PATCH" "/repos/ToQoz/config/git/refs/heads/main")
      (request "PUT" "/repos/toqoz/config/contents/flake.nix")
      (request "POST" "/repos/toqoz/config/merges")
    ]
    ++ onForge01 (hold "config-merge") [
      (graphql (merge configPr))
      (graphql (autoMerge configPr))
      (graphql (t3Merge configPr))
      (graphql (t3AutoMerge configPr))
      (graphql (t3Enqueue configPr))
      # An ID in the old format does not say which repository it is in.
      (graphql (merge "MDExOlB1bGxSZXF1ZXN0MQ=="))
    ]
    ++ onForge01 (hold "config-branch-delete") [
      (graphql (t3DeleteBranch "R_kgDOGN_pUQ"))
      (graphql (t3DeleteBranch "MDEwOlJlcG9zaXRvcnk0MTczMjc0NDE="))
      (graphql (t3DeleteBranch "something-new"))
    ]
    ++ onForge01 (deny "merge-form") [
      (mutation ''mergePullRequest(input: {pullRequestId: "${configPr}"}) { clientMutationId }'')
      (mutation ''m: enablePullRequestAutoMerge(input: {pullRequestId: "${otherPr}"}) { clientMutationId }'')
      (graphql (merge otherPr // { query = "${(merge otherPr).query} "; }))
      (graphql (t3Merge otherPr // {
        query = lib.replaceStrings [ "{number " ] [ "{number}mutation x{mergePullRequest(input:{pullRequestId:\"${configPr}\"}){clientMutationId}}fragment y on PullRequest{" ] (t3Merge otherPr).query;
      }))
    ]
    ++ onForge01 (deny "graphql-branch") [
      (mutation ''updateRef(input: {refId: "x", oid: "y"}) { clientMutationId }'')
      (mutation ''updateRefs(input: {repositoryId: "R_kgDOABCDEQ", refUpdates: []}) { clientMutationId }'')
      (mutation ''createCommitOnBranch(input: {}) { clientMutationId }'')
    ]
    # A denial wins over an approval in the same request.
    ++ [{
      request = mutation ''updateRepository(input: {}) { clientMutationId } updateRef(input: {}) { clientMutationId }'';
      forge01 = deny "graphql-branch";
      remilis = hold "graphql-settings";
    }]
    ++ everywhere (hold "graphql-settings") [
      (mutation ''updateRepository(input: {}) { clientMutationId }'')
      (mutation ''deleteBranchProtectionRule(input: {}) { clientMutationId }'')
    ]
    ++ everywhere (hold "repository-settings") [
      (request "DELETE" "/repos/example/repo")
      (request "PATCH" "/repos/toqoz/whit")
      (request "PATCH" "/repos/toqoz/config")
      (request "PUT" "/repos/toqoz/whit/actions/secrets/TOKEN")
      (request "POST" "/repos/toqoz/whit/keys")
      (request "DELETE" "/repos/toqoz/whit/branches/release/1.0/protection")
    ]
    ++ everywhere (deny "numeric-repository-writes") [
      (request "PUT" "/repositories/417327441/contents/flake.nix")
    ]
    ++ everywhere allow [
      (git "/toqoz/config.git/git-receive-pack" "refs/heads/feat/x")
      (git "/toqoz/whit.git/git-receive-pack" "refs/heads/main")
      (request "GET" "/repos/toqoz/config/contents/flake.nix")
      (request "POST" "/repos/toqoz/config/pulls")
      (request "PATCH" "/repos/toqoz/config/pulls/3")
      (request "POST" "/repos/toqoz/config/pulls/3/comments")
      (request "POST" "/repos/toqoz/config/issues/3/comments")
      (request "PUT" "/repos/toqoz/config-tools/contents/a")
      (request "PUT" "/repos/toqoz/whit/pulls/3/merge")
      (request "PUT" "/repos/toqoz/whit/actions/variables/NAME")
      (graphql (merge otherPr))
      (graphql (autoMerge otherPr))
      (graphql (t3Merge otherPr))
      (graphql (t3AutoMerge otherPr))
      (graphql (t3Enqueue otherPr))
      (graphql (t3DeleteBranch "R_kgDOABCDEQ"))
      (graphql (t3DeleteBranch "MDEwOlJlcG9zaXRvcnkxMjM0NTY3ODk="))
      (mutation ''createPullRequest(input: {}) { clientMutationId }'')
      # Text that only mentions a mutation is data, not a request for it.
      (graphql { query = "mutation($body: String!) { addComment(input: {body: $body}) { clientMutationId } }"; variables.body = "mergePullRequest"; })
    ];

  fixture = machine: case: {
    action = {
      host = case.request.host or "api.github.com";
      http = {
        headers = { Authorization = [ "***" ]; Content-Type = [ "application/json" ]; }
          // case.request.headers or { };
      } // removeAttrs case.request [ "host" "headers" ];
    };
    match = { endpoint = "https.${machine}"; } // case.${machine};
  };
  fixtures = lib.listToAttrs (lib.concatMap
    (machine: lib.imap1
      (i: case: lib.nameValuePair
        "${machine}-${lib.fixedWidthNumber 2 i}-${case.${machine}.rule or "allow"}.json"
        (builtins.toJSON (fixture machine case)))
      cases)
    (lib.attrNames machines));
in
assert lib.assertMsg (
  firewall.enable
  && lib.all (port: !(lib.elem port firewall.allowedTCPPorts || lib.elem port firewall.allowedUDPPorts))
    [ cfg.dashboardPort cfg.wireguardPort ]
  && lib.all
    (name:
      !(lib.elem cfg.dashboardPort firewall.interfaces.${name}.allowedTCPPorts)
      && (name == cfg.tailnetInterface
        || !(lib.elem cfg.wireguardPort firewall.interfaces.${name}.allowedUDPPorts)))
    (lib.attrNames firewall.interfaces)
) "the dashboard's port must be closed, and the WireGuard port open on the tailnet interface only";
assert lib.assertMsg (
  harbor01.services.tailscale.serve.services.${cfg.tailscaleService}.endpoints
    == { "tcp:443" = "tls-terminated-tcp://${dashboard}"; }
  && setsTo "dashboard_listen" "${dashboard}\""
  && setsTo "public_url" "https://${cfg.tailscaleService}."
  && setsTo "endpoint" "${harbor01.networking.hostName}."
) "the dashboard must be on loopback behind its Tailscale Service, and WireGuard must bypass the Service";
assert lib.assertMsg (
  service.User == "clawpatrol"
  && service.StateDirectoryMode == "0700"
  && service.NoNewPrivileges
  && !(lib.elem "clawpatrol" harbor01.users.users.nixos.extraGroups)
) "the tokens must be readable by the gateway's own account only";
assert lib.assertMsg (
  lib.all
    (home:
      lib.hasAttr "${home.home.homeDirectory}/.config/clawpatrol/wg.conf"
        home.launchd.agents.github-gateway.config.KeepAlive.PathState
      && lib.any (include: include.path == "~/.local/state/github-gateway/gitconfig")
        home.programs.git.includes)
    (lib.attrValues machines)
) "a machine must follow the gateway only after it has joined";
assert lib.assertMsg (
  lib.all
    (machine: lib.hasInfix "\nprofile \"${machine}\" {" (builtins.readFile cfg.configFile))
    (lib.attrNames machines)
) "every machine with the gateway client needs a profile in gateway.hcl";
pkgs.runCommand "harbor01-clawpatrol-contract"
  {
    nativeBuildInputs = [ clawpatrol ];
    passthru = { inherit fixtures; };
  } ''
  cp -r ${pkgs.linkFarm "clawpatrol-fixtures" (lib.mapAttrs pkgs.writeText fixtures)} fixtures
  clawpatrol test ${cfg.configFile} fixtures > "$out" || { cat "$out" >&2; exit 1; }
''
