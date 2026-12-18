{
  buildGoModule,
  fetchFromGitHub,
  lib,
}:

buildGoModule rec {
  pname = "syno";
  version = "0.7.0";

  # The agent skill ships in this source tree under `skills/`;
  # home/agents/agent-skills reads it from `src` so the CLI and its
  # instructions stay on the same tag.
  src = fetchFromGitHub {
    owner = "babarot";
    repo = "syno";
    rev = "v${version}";
    hash = "sha256-90OWKkvT/jkW1UvgwLVy4Py1Y+WoY5NO4XySdDSicnk=";
  };

  vendorHash = "sha256-2P5XdsUPe8eb1Z8QDnR0SFt9lVZMAxwpmUe0Vql9w40=";

  env.CGO_ENABLED = 0;

  # Matches the upstream goreleaser build; the version itself is a constant
  # in the source.
  ldflags = [
    "-s"
    "-w"
    "-X github.com/babarot/syno/internal/version.Source=release"
  ];

  meta = {
    description = "CLI and MCP server for inspecting a Synology NAS";
    homepage = "https://github.com/babarot/syno";
    license = lib.licenses.mit;
    mainProgram = "syno";
  };
}
