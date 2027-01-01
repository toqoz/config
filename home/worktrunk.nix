{ ... }:
{
  programs.worktrunk = {
    enable = true;
    settings = {
      worktree-path = "~/src/worktrees/{{ repo }}/{{ branch | sanitize }}";
      # Copy dependencies and build caches before work starts.
      pre-start.copy-ignored = "wt step copy-ignored";
      step.copy-ignored.exclude = [
        ".env"
        ".env.*"
        "*.env"
        ".agents/"
        ".claude/"
      ];
    };
  };
}
