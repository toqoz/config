-- Key bindings carried over from home/tmux: ctrl+t is the prefix, so every
-- binding is a sequence that starts with it.

-- ctrl+t starts sequences and no longer reaches the terminal on its own;
-- pressing it twice sends it through.
rex.bind("ctrl+t>ctrl+t", "pane.send_key", { key = "ctrl+t" })

rex.bind("ctrl+t>ctrl+r", "client.config.reload")

-- Splits and tabs
rex.bind("ctrl+t>shift+\\", "pane.split", { direction = "right" })
rex.bind("ctrl+t>-", "pane.split", { direction = "down" })
rex.bind("ctrl+t>c", "client.tab.new")
rex.bind("ctrl+t>1", "pane.move_to_new_tab")

rex.bind("ctrl+t>s", "session.switch")

-- Pane focus
rex.bind("ctrl+t>h", "pane.focus", { direction = "left" })
rex.bind("ctrl+t>j", "pane.focus", { direction = "down" })
rex.bind("ctrl+t>k", "pane.focus", { direction = "up" })
rex.bind("ctrl+t>l", "pane.focus", { direction = "right" })

-- Pane resize
rex.bind("ctrl+t>ctrl+h", "pane.resize", { amount = 6, direction = "left" })
rex.bind("ctrl+t>ctrl+l", "pane.resize", { amount = 6, direction = "right" })
rex.bind("ctrl+t>ctrl+j", "pane.resize", { amount = 6, direction = "down" })
rex.bind("ctrl+t>ctrl+k", "pane.resize", { amount = 6, direction = "up" })

-- Rex has no repeat timer like tmux's `bind -r`. ctrl+t then r enters a mode
-- where the resize keys repeat without the prefix; enter or escape leaves it.
rex.mode("repeat", { exclusive = true })
rex.bind("ctrl+t>r", "client.mode.enter", { name = "repeat" })
rex.bind("repeat/enter", "client.mode.exit")
rex.bind("repeat/escape", "client.mode.exit")
rex.bind("repeat/ctrl+h", "pane.resize", { amount = 6, direction = "left" })
rex.bind("repeat/ctrl+l", "pane.resize", { amount = 6, direction = "right" })
rex.bind("repeat/ctrl+j", "pane.resize", { amount = 6, direction = "down" })
rex.bind("repeat/ctrl+k", "pane.resize", { amount = 6, direction = "up" })
