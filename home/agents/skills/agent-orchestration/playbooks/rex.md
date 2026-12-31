# Rex Playbook

Use this playbook only after the [shared orchestration workflow](../SKILL.md)
has been explicitly invoked. All roles and review rules there apply.

## Connect

For sessions on the same machine, use `rex` directly. For a remote machine, use
Rex over SSH:

```sh
rex -S ssh://agent@forge01 ls
```

Add the same `-S ssh://agent@forge01` option to each command below when working
remotely. The worktree must exist on the machine running the session.

## Start agents

Create a separate session for each implementer and reviewer. Set `--cwd` to the
absolute worktree path and use the command from the shared routing table.

```sh
rex new implement-<task> --cwd <worktree> --interactive --keep-open -- claude --model claude-opus-5-6
rex new review-<task> --cwd <worktree> --interactive --keep-open -- codex -m gpt-6.3-astra
```

Once the agent is ready, send its brief. `rex send` does not append a newline,
so follow it with Enter. Always name the session explicitly.

```sh
rex send -s implement-<task> '<brief>'
rex send-key -s implement-<task> enter
```

Start a new reviewer session for each PR and for each re-review. Do not resume
another session or send the implementation history to a reviewer. Write
multiline briefs to a file and point the reviewer to that file only if the file
itself contains nothing beyond the allowed review inputs.

## Collect results

```sh
rex capture -s implement-<task> --trim --unwrap
rex events -s implement-<task>
rex wait --for 10m implement-<task>
```

Use `rex events` to follow an interactive session's state, then read its output
with `rex capture`. `rex wait` waits for the child process or session to end,
so an interactive agent that remains open does not cause it to return merely
because a turn finished.

When finished, close only the sessions created for this task with
`rex kill <session>`.
