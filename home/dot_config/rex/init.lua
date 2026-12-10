-- Rex keybindings, mirroring tmux.conf (prefix = ctrl+b) so muscle memory carries over.
-- Reload after editing: rex config reload

-- tmux's `bind -r` lets a key repeat without pressing the prefix again. Rex has no
-- per-binding repeat, so repeatable keys also live in this mode: ctrl+b r, then
-- press them freely, enter/escape to leave.
rex.mode("repeat", { exclusive = true })
rex.bind("ctrl+b>r", "client.mode.enter", { name = "repeat" })
rex.bind("repeat/enter", "client.mode.exit")
rex.bind("repeat/escape", "client.mode.exit")

-- Double the prefix to send a literal ctrl+b to the program (tmux send-prefix).
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })

-- tmux prefix+c: new tab (tmux window).
rex.bind("ctrl+b>c", "client.tab.new")

-- tmux prefix+[: copy mode (scroll back, search, select, yank). Rex's copy mode already
-- uses tmux's vi keys inside: v / V / ctrl+v select, y yanks, / searches, esc or q exits.
rex.bind("ctrl+b>[", "pane.copy_mode.enter")

-- tmux prefix+h/j/k/l: pane focus (vim-style).
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.bind("ctrl+b>" .. key, "pane.focus", { direction = direction })
  rex.bind("repeat/" .. key, "pane.focus", { direction = direction })
end

-- tmux prefix+ctrl+h / ctrl+l: previous / next tab.
rex.bind("ctrl+b>ctrl+h", "client.tab.previous")
rex.bind("repeat/ctrl+h", "client.tab.previous")
rex.bind("ctrl+b>ctrl+l", "client.tab.next")
rex.bind("repeat/ctrl+l", "client.tab.next")

-- tmux prefix+N / P: move the current tab down / up in the sidebar tab list
-- (Rex's forward / backward in tab order).
rex.bind("ctrl+b>shift+n", "client.tab.move.forward")
rex.bind("repeat/shift+n", "client.tab.move.forward")
rex.bind("ctrl+b>shift+p", "client.tab.move.backward")
rex.bind("repeat/shift+p", "client.tab.move.backward")

-- tmux prefix+L / Cmd+L: jump back to the last session via `sesh last`. sesh only
-- detects Rex when REX_BLOCK is set, and picks the app to switch from SESH_REX_CLIENT,
-- so pass both from the action context. The PATH covers both Homebrew prefixes because
-- the server may start with a minimal PATH.
rex.action{
  name = "sesh_last_session",
  title = "Switch to Last Session (sesh)",
  description = "Run `sesh last` to jump back to the previously shown session.",
  run = function(ctx)
    local r, err = rex.exec({
      "sh", "-c",
      'PATH="/opt/homebrew/bin:/home/linuxbrew/.linuxbrew/bin:/usr/local/bin:$PATH" sesh last',
    }, {
      env = { REX_BLOCK = ctx.block_id or "", SESH_REX_CLIENT = ctx.client_id or "" },
    })
    if r == nil then error(err, 0) end
    if not r.ok then error(r.stderr ~= "" and r.stderr or r.stdout, 0) end
  end,
}
rex.bind("cmd+l", "sesh_last_session")

-- Rex has no popup, so sesh TUIs run in a floating layer. The layer closes by itself
-- when the command exits (after a pick or on escape). sesh reads the session's tiled
-- pane, and the focused one when it is tiled; with a floating pane focused it falls back
-- to the first tiled pane. So a command that reads the pane (`sesh url`) starts the layer
-- unfocused, then focuses it once sesh has captured the pane. Closing the layer leaves
-- focus on a neighbouring pane, so the command ends by focusing the pane the action
-- started from.
local function sesh_float(ctx, command, reads_pane)
  local focus_after_capture = ""
  if reads_pane then
    focus_after_capture = '(sleep 0.8; rex focus "$REX_BLOCK" >/dev/null 2>&1) & '
  end
  local refocus = ""
  if ctx.block_id then
    refocus = '; rex focus -s "' .. ctx.session_id .. '" "' .. ctx.block_id .. '" >/dev/null 2>&1'
  end
  local _, err = rex.session.new_layer {
    session_id = ctx.session_id,
    bounds = { 0.1, 0.1, 0.8, 0.7 },
    focus = not reads_pane,
    layout = rex.layout.block {
      flavor = "com.superlogical.terminal.shell",
      label = "sesh",
      options = {
        -- Lets ~/.local/bin/sesh-rex-links read the pane's hidden hyperlinks.
        env = { SESH_ORIGIN_SESSION = ctx.session_id, SESH_ORIGIN_BLOCK = ctx.block_id },
        command = {
          "sh", "-c",
          'export PATH="/opt/homebrew/bin:/home/linuxbrew/.linuxbrew/bin:/usr/local/bin:$PATH"; ' .. focus_after_capture .. command .. refocus,
        },
      },
    },
  }
  if err ~= nil then error(err, 0) end
end

-- tmux prefix+K / Cmd+K: sesh session picker.
rex.action{
  name = "sesh_picker",
  title = "Open Session Picker (sesh)",
  description = "Run `sesh picker` in a floating pane to switch or create sessions.",
  run = function(ctx) sesh_float(ctx, "sesh picker --icons --hide-duplicates") end,
}
rex.bind("cmd+k", "sesh_picker")

-- Cmd+U: pick links from the current pane and open them in the browser.
rex.action{
  name = "sesh_url",
  title = "Open Links from Pane (sesh)",
  description = "Run `sesh url` in a floating pane to open links found in the current pane.",
  run = function(ctx) sesh_float(ctx, "sesh url", true) end,
}
rex.bind("cmd+u", "sesh_url")

-- tmux `bind -n C-h/j/k/l`: move between panes without the prefix, but pass the key
-- through when (n)vim runs in the pane so its own split navigation keeps working.
-- Same rule as tmux's is_vim regex: ^g?(view|n?vim?)(diff)?$ on the program name.
local function is_vim(name)
  name = (name or ""):match("[^/]*$"):gsub("^g", ""):gsub("diff$", "")
  return name == "view" or name == "vi" or name == "vim" or name == "nvi" or name == "nvim"
end

local ctrl_key = { left = "ctrl+h", down = "ctrl+j", up = "ctrl+k", right = "ctrl+l" }

rex.action{
  name = "vim_aware_focus",
  title = "Focus Pane (vim-aware)",
  description = "Focus the neighbouring pane, or send the ctrl key on to vim when it is running.",
  args = { direction = "string" },
  run = function(ctx, args)
    local proc = rex.block.call("com.superlogical.terminal", "process", {})
    local fg = proc and proc.foreground or {}
    if is_vim(fg.argv0) or is_vim(fg.name) then
      rex.client.queue("pane.send_key", { key = ctrl_key[args.direction] })
    else
      rex.client.queue("pane.focus", { direction = args.direction })
    end
  end,
}

for direction, key in pairs(ctrl_key) do
  rex.bind(key, "vim_aware_focus", { direction = direction })
end
