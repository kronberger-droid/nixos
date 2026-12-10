# Import modular configuration files
source ~/.config/nushell/utilities.nu

$env.config = {
	show_banner: false
	# Every host runs the upstream-main nushell from the shared overlay, which
	# has the helix edit mode; there is no vi fallback.
	edit_mode: helix
	buffer_editor: 'hx'
	# sqlite keeps cwd, exit status and duration per entry, and lets single
	# entries be removed with `query db "DELETE FROM history WHERE ..."`.
	history: {
		file_format: sqlite
		# Up-arrow and hints stay within the session, plus what was there
		# before it started. Everything is still written to the one file.
		isolation: true
	}
	# set to true to make shift+enter insert a newline
	use_kitty_protocol: true
	cursor_shape: {
		vi_insert: line
		vi_normal: block
		emacs: line
		helix_normal: block
		helix_select: underscore
		helix_insert: line
	}
	# No `color_config` key: the selection colors are generated from the base16
	# scheme and layered on after this record by nushell.nix, since a static
	# .nu file can't interpolate config.scheme.
	shell_integration: {
		osc133: true
		osc633: true
		reset_application_mode: true
	}
	# No `keybindings` or `menus` key: assigning either replaces nushell's whole
	# default list (Tab completion included), so keybindings are appended below
	# and the default menus stay untouched.
}

# The status line under the prompt (nushell#19403): keep the errors, drop the
# signature, type and preview, which say little for anything that isn't a builtin.
$env.config.status_line = {enable: true, errors: true, signature: false, type: false, preview: false}

# gstat keeps the repository of its last call open, which is half of what
# makes it fast. Nushell stops an idle plugin after 10s by default and the
# handle goes with it, so give this one long enough to survive reading output.
$env.config.plugin_gc.plugins.gstat = {enabled: true, stop_after: 10min}

# Keeps the last result as `$ans.last`, which is off at the default of 0.
# The budget is per shell and a larger result is cut down to fit it.
$env.config.max_last_result_size = 10mb

# Bracket and quote auto-pairing (nushell#19199, main only until 0.118).
$env.config.auto_pairs.enable = true

# Starting from the defaults keeps this stable if the file is sourced again.
# The helix_* modes need the upstream-main nushell from the shared overlay.
$env.config.keybindings = (config default).keybindings ++ [{
	name: accept_completion
	modifier: control
	keycode: char_f
	mode: [helix_insert helix_normal vi_insert vi_normal]
	event: { send: HistoryHintComplete }
} {
	# One whitespace-delimited token of the hint; moves a word right without one.
	name: accept_hint_word
	modifier: control
	keycode: char_g
	mode: [helix_insert helix_normal vi_insert vi_normal]
	event: {
		until: [
			{ send: HistoryHintWordComplete }
			{ edit: MoveWordRight }
		]
	}
}]
