# Contract of ras01's GitHub gateway: where it can be reached, how it runs, and
# what the policy allows. The policy cases replay requests through Claw Patrol's
# own matcher, so a rule that stops matching fails here.
{ pkgs, lib, ras01, forge }:
let
  cfg = ras01.services.clawpatrol;
  service = ras01.systemd.services.clawpatrol.serviceConfig;
  firewall = ras01.networking.firewall;
  agent = forge.launchd.agents.github-gateway.config;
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
  push = ref: "00a80000000000000000000000000000000000000000 1111111111111111111111111111111111111111 ${ref} report-status";

  request = method: path: { inherit method path; };
  git = path: ref: request "POST" path // { host = "github.com"; body = push ref; };
  graphql = body: request "POST" "/graphql" // { body = builtins.toJSON body; };
  mutation = text: graphql { query = "mutation { ${text} }"; };

  denied = rule: requests: map (r: { inherit rule; request = r; }) requests;
  allowed = map (r: { rule = null; request = r; });

  cases =
    denied "config-main-push" [
      (git "/toqoz/config.git/git-receive-pack" "refs/heads/main")
      (git "/ToQoz/Config/git-receive-pack" "refs/heads/main")
      (git "/toqoz/config.git/git-receive-pack" "refs/heads/x" // { headers.Content-Encoding = [ "gzip" ]; })
    ]
    ++ denied "config-api-writes" [
      (request "PUT" "/repos/toqoz/config/pulls/3/merge")
      (request "PATCH" "/repos/ToQoz/config/git/refs/heads/main")
      (request "PUT" "/repos/toqoz/config/contents/flake.nix")
      (request "POST" "/repos/toqoz/config/merges")
      (request "PATCH" "/repos/toqoz/config")
    ]
    ++ denied "config-merge" [
      (graphql (merge configPr))
      (graphql (autoMerge configPr))
      # An ID in the old format does not say which repository it is in.
      (graphql (merge "MDExOlB1bGxSZXF1ZXN0MQ=="))
    ]
    ++ denied "merge-form" [
      (mutation ''mergePullRequest(input: {pullRequestId: "${configPr}"}) { clientMutationId }'')
      (mutation ''m: enablePullRequestAutoMerge(input: {pullRequestId: "${otherPr}"}) { clientMutationId }'')
      (graphql (merge otherPr // { query = "${(merge otherPr).query} "; }))
    ]
    ++ denied "graphql-branch-and-settings" [
      (mutation ''updateRef(input: {refId: "x", oid: "y"}) { clientMutationId }'')
      (mutation ''createCommitOnBranch(input: {}) { clientMutationId }'')
      (mutation ''updateRepository(input: {}) { clientMutationId }'')
      (mutation ''deleteBranchProtectionRule(input: {}) { clientMutationId }'')
    ]
    ++ denied "repository-settings" [
      (request "DELETE" "/repos/kidscannon/study")
      (request "PATCH" "/repos/toqoz/whit")
      (request "PUT" "/repos/toqoz/whit/actions/secrets/TOKEN")
      (request "POST" "/repos/toqoz/whit/keys")
      (request "DELETE" "/repos/toqoz/whit/branches/release/1.0/protection")
    ]
    ++ denied "numeric-repository-writes" [
      (request "PUT" "/repositories/417327441/contents/flake.nix")
    ]
    ++ allowed [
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
      (mutation ''createPullRequest(input: {}) { clientMutationId }'')
      # Text that only mentions a mutation is data, not a request for it.
      (graphql { query = "mutation($body: String!) { addComment(input: {body: $body}) { clientMutationId } }"; variables.body = "mergePullRequest"; })
    ];

  fixture = case: {
    action = {
      host = case.request.host or "api.github.com";
      http = {
        headers = { Authorization = [ "***" ]; Content-Type = [ "application/json" ]; }
          // case.request.headers or { };
      } // removeAttrs case.request [ "host" "headers" ];
    };
    match = {
      endpoint = "https.github";
      verdict = if case.rule == null then "allow" else "deny";
    } // lib.optionalAttrs (case.rule != null) { inherit (case) rule; };
  };
  fixtures = lib.listToAttrs (lib.imap1
    (i: case: lib.nameValuePair
      "${lib.fixedWidthNumber 2 i}-${if case.rule == null then "allow" else case.rule}.json"
      (builtins.toJSON (fixture case)))
    cases);
in
assert lib.assertMsg (
  firewall.enable
  && lib.all (port: !(lib.elem port firewall.allowedTCPPorts || lib.elem port firewall.allowedUDPPorts))
    [ cfg.dashboardPort cfg.wireguardPort ]
  && lib.all
    (name:
      name == cfg.tailnetInterface
      || !(lib.elem cfg.dashboardPort firewall.interfaces.${name}.allowedTCPPorts
        || lib.elem cfg.wireguardPort firewall.interfaces.${name}.allowedUDPPorts))
    (lib.attrNames firewall.interfaces)
) "the gateway's ports must be open on the tailnet interface only";
assert lib.assertMsg (
  service.User == "clawpatrol"
  && service.StateDirectoryMode == "0700"
  && service.NoNewPrivileges
  && !(lib.elem "clawpatrol" ras01.users.users.nixos.extraGroups)
) "the tokens must be readable by the gateway's own account only";
assert lib.assertMsg (
  lib.hasAttr "${forge.home.homeDirectory}/.config/clawpatrol/wg.conf" agent.KeepAlive.PathState
  && lib.any (include: lib.hasSuffix "/github-gateway/gitconfig" include.path) forge.programs.git.includes
) "forge01 must follow the gateway only after it has joined";
pkgs.runCommand "ras01-clawpatrol-contract"
  {
    nativeBuildInputs = [ clawpatrol ];
    passthru = { inherit fixtures; };
  } ''
  cp -r ${pkgs.linkFarm "clawpatrol-fixtures" (lib.mapAttrs pkgs.writeText fixtures)} fixtures
  clawpatrol test ${cfg.configFile} fixtures > "$out" || { cat "$out" >&2; exit 1; }
''
