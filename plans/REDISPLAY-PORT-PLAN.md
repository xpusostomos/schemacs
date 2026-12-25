# Redisplay repair plan: port Emacs's display engine, remove host fast paths

## Why this plan exists

The redisplay drifted from a faithful port of GNU Emacs's C redisplay
into a host-specific Scheme renderer with its own caches, allocation
fast paths and row producer. `glyph.scm` and `matrix.scm` mirror
`struct glyph`, `struct glyph_row` and `struct glyph_matrix`, but the code
that fills and draws those structures (`build-row!`, `line-slice-glyphs`,
`write-glyphs!`, line-slice caches, row reuse, mode-line shortcuts) is our
own design rather than `xdisp.c`'s display iterator and `dispnew.c`'s
update machinery.  Glyph characters were even changed from Emacs's
integer character codes to Scheme strings to accommodate that renderer.

This plan removes the speculative departures and replaces the substitute
redisplay with the actual Emacs architecture, bottom-up.

The general rule is recorded in `AGENTS.md` ("The repair rule: do not
invent host mechanisms to replace Emacs's own").

## Phase 0 — Back out speculative fast paths

1. Preserve a backup ref at the current state before surgery.
2. Remove the optimization-only changes from the six commits after the
   mixed `35df3a2` commit:
   - `61a8396`: mode-line element shortcuts, cached mule-info/mode-name
     objects, direct face-run walk
   - `45292ca`: reused line-cache record, colour/face-metric caches
   - `0afe915`: fixed-arity hook runners, cached geometry, line-texts
     memoization, per-call internal define moves
   - `f88966d`: `case-lambda` rest-list avoidance
   - `38189a9`: window-cell rest-list avoidance
   - `a2573fe`: plain-buffer shortcuts, single-run measurement, mode-line
     key shortcuts, `with-current-buffer` fast path
3. Remove the host redisplay optimizations mixed into `35df3a2`,
   preserving the porting work in that commit:
   - line-slice cache and line-text memoization; plain-buffer shortcuts
   - row reuse, `try_window_id` adaptation, scroll-copy adaptation,
     cursor fast path, gap-scan `%count-lines`
   - `end_unchanged`/unchanged-modiff fields and `BUF_COMPUTE_UNCHANGED`
     additions made for row reuse
   - mode-line allocation/formatting shortcuts, interval/concat
     shortcuts, cached geometry/face objects
   - `buffer-has-overlays?` fast path if its only use was the row walk
4. Keep actual correctness fixes:
   - `cursor-screen-position` out-of-range crash
   - `remove-text-properties` marker validation and
     `validate-interval-range` swap fix
   - forkpty `%child-setup-tty` race fix and its regression test
   - pty-check/tramp-test robustness fixes
5. Keep porting work in `35df3a2` (TRAMP, xref, Ediff, Dired search,
   pulse, color, filelock, etc.) and keep UI backend-hardware adapters
   isolated in `ui/gtk` only when they do not dictate shared redisplay.
6. Remove optimization-specific tests/docs and regenerate/compile
   `schemacs/imports.scm`.

Deliverable: a clean compile and full suite with no speculative redisplay
fast paths, caches or host row reuse.

## Phase 1 — Correct glyph/row/matrix structures

Port the structures again, strictly from Emacs source:

- `struct glyph` (`src/dispextern.h:472`): `glyph_type` enum as carried,
  integer `u.ch` for `CHAR_GLYPH` (code point, matching the buffer's
  integer store), integer `face_id`, `pixel_width`, `padding_p`,
  `voffset`, box flags as needed.  **Do not store strings in
  `glyph-char`.**
- `struct glyph_row` (`dispextern.h:918`) and `struct glyph_matrix`
  (`dispnew.c`): fields in Emacs order, current/desired matrices,
  `row_equal_p`, `assign_row`, `swap_glyph_pointers`, matrix allocation
  and resize rules, glyph pools or equivalent Emacs-owned storage.
- Display/overlay strings are input to the display iterator and become
  individual glyphs; special display specs use the appropriate glyph
  type (`STRETCH_GLYPH`, etc.) as Emacs does.
- Update terminal/Gtk backends to consume integer glyphs and glyph rows.

Deliverable: glyph/matrix unit tests against Emacs conventions, including
integer glyph characters and row equality.

## Phase 2 — Port the display iterator from `xdisp.c`

Port in `schemacs/xdisp.scm` in Emacs file order, bottom-up:

- `struct it` and setup: `init_iterator`, `init_from_display_pos`,
  `setup_iterator`, `push_it`, `pop_it`, display-position state.
- Property/overlay/invisibility handling: `handle_stop`,
  `handle_display_prop`, `handle_invisible_prop`,
  `handle_single_display_spec`, `next_overlay_string`.
- Element production: `get_next_display_element`,
  `next_element_from_buffer`, `next_element_from_string`,
  `next_element_from_display_vector`.
- Row construction: `display_line`, `display_string`, `append_glyph`,
  `append_space_for_newline`, stretch/truncation/continuation glyphs,
  wrapping, truncation, hscroll, tabs, faces, mode/tab/echo lines as
  carried.
- Remove `build-row!`/`line-slice-glyphs`/`line-display-texts` as the
  production row-filling path only when the corresponding Emacs function
  has been ported and covers the feature.

Start with plain text, faces, tabs, wrapping/truncation, then display
properties, overlay strings, invisibility, margins/fringes/mode lines.
No private fast paths in the iterator.

## Phase 3 — Port update and scrolling from `dispnew.c`/`xdisp.c`

Only after rows come from the faithful iterator:

- `update_window`, `update_window_line`, `update_text_area`
- `scrolling_window`, `scroll_run_hook` (backend copy method)
- `try_window_reusing_current_matrix`
- `try_window_id`, `find_last_unchanged_at_beg_row`,
  `find_first_unchanged_at_end_row`
- `BUF_COMPUTE_UNCHANGED` / `beg_unchanged` / `end_unchanged` exactly as
  Emacs maintains them in `insdel.c`/`textprop.c`/`buffer.c`
- `set_cursor_from_row` and posn/mouse geometry over the matrices
- `redisplay_window`'s start-position decision path

These replace the removed host row-reuse/scroll/cache code; they must not
coexist with a parallel Scheme fast path.

## Phase 4 — Port the draw path

Port Emacs's glyph-string driver:

- `draw_glyphs` / `draw_glyph_string` (`xdisp.c`)
- backend methods corresponding to `pgtk_draw_glyph_string` and
  `tty_draw_glyph_string`
- Pango/cairo and ncurses remain only the backend's paint mechanism.

## Verification and performance rule

- Keep the existing suites and add targeted glyph/matrix/iterator tests.
- Use the pty battery and screen/matrix checks for redisplay features.
- Do not measure allocation counters as a success criterion; measure
  wall-clock on a real visible lag only after the faithful path works.
- Any remaining host adaptation is recorded in `DEPARTURES.md` and is
  confined to a backend/FFI boundary.

## Status

- Phase 0 is done on 2026-12-23: the six speculative optimization commits
  and the host redisplay fast paths inside `35df3a2` are backed out;
  porting work and correctness fixes are preserved. See the Phase 0
  handoff at the end of `AGENTS.md`.
- Phase 1a is done: glyph fields/charpos/object and integer glyph
  characters are in place and the bridge row builder expands strings to
  one glyph per character. The current row builder is still temporary.
- Phase 1b is done: `struct glyph_row` carries Emacs's fields and flags
  in Emacs order, with `glyphs`/`used` as four-entry area vectors and
  `continuation_lines_width` replacing the boolean; `struct glyph_matrix`
  carries Emacs's fields including window geometry, margins, flags,
  buffer and restriction bounds. `clear_glyph_matrix` clears enabled
  flags only and desired rows are cleared with `clear_glyph_row` before
  being built, as in `dispnew.c`.
- Phase 2 has started: the display iterator core is ported - `struct it`
  and its stack entry, the iterator enums, `init_iterator`, `reseat`/
  `reseat_1`, `compute_stop_pos`, `handle_stop` with the fontified and
  face handlers, `next_element_from_buffer`/`_string`/`_display_vector`,
  `get_next_display_element` (control-character translation), and
  `set_iterator_to_next` (with `it-push!`/`it-pop!`), and the glyph
  producer (`append_glyph`, `take_vertical_position_into_account`,
  `produce_glyphs` for characters/newline/tab using the display's
  `face-text-width`/`face-metrics` and the display face-attribute cache).
  `display_line` (first tranche), `append_space_for_newline`,
  `produce_special_glyphs`, `compute_line_metrics`,
  `take_vertical_position_into_account` and `copy_it` (`SAVE_IT`) are
  ported too: plain text, faces, tabs, newlines, window wrap and
  truncation build a row and compute its hash. The bridge row builder
  remains the production path until display/invisible/overlay property
  handlers, word-wrap wrap points, margins/fringes/mode lines and the
  update path land.
- Phase 2d is done: `handle_display_prop`/`handle_display_spec`/
  `handle_single_display_spec` carry string display specs, margins and
  fringe bitmaps; `handle_invisible_prop`, `setup_for_ellipsis`,
  `skip_invisible` and `get-char-property-and-overlay` are in;
  `handle_stop` runs fontified/face/display/invisible and sets up the
  ellipsis display vector. Overlay strings and the unhandled display
  sub-specs remain for the next tranches.
- Phase 2e is done: `display_line` carries the `WORD_WRAP` wrap-point
  machinery (`char_can_wrap_before`/`after`, `may_wrap`, `wrap_it`/
  `prev_it` snapshots, `back_to_wrap`) and `struct it` snapshots copy
  `current`/`start` positions; `*word-wrap-by-category*` is a
  define-custom parameter. Overlay strings, the rest of display
  sub-specs and `move_it_*` remain.
- Phase 2f is done: the overlay-string machinery (`load-overlay-strings`,
  `get-overlay-strings(-1)`, `handle-overlay-change`,
  `next-overlay-string`, entry ordering and chunking) is in the
  iterator, wired through `handle_stop`, `handle_invisible_prop`,
  `next_element_from_buffer` and `set_iterator_to_next`.
- Phase 2g is done: `handle_face_prop` computes string faces through
  `underlying-face-id`, `face-for-overlay-string`, `face-at-string-
  position` and `it-from-overlay`.
- Phase 2h is done: stretch glyphs and `(space ...)` display specs
  (`it-calc-pixel-width-or-height`, `append-stretch-glyph`,
  `produce-stretch-glyph`, `next-element-from-stretch`, and the
  `handle_single_display_spec` space branch).
- Phase 2i is done: `display_line`'s margin-area branch and the
  `(space-width ...)` / `(raise ...)` non-replacing display specs.
- Phase 2j is done: `(height ...)` (with `smaller_face` /
  `face_with_height`), `(slice ...)`, `(min-width (WIDTH))` (with
  `display_min_width` and its end checks), `(when FORM . VALUE)` and
  `(disable-eval PROP)`; the `+`/`-` head symbols of
  `it-calc-pixel-width-or-height` are fixed.
- Phase 2k is done: `line-prefix` / `wrap-prefix` properties and
  buffer-local variables, `push_prefix_prop`, `get_it_property`,
  `get_line_prefix_it_property` and `handle_line_prefix`, wired into
  `display_line` at row start and after a leading margin element.
- Phase 2l is done: `reseat_to_string`, `display_string`,
  `insert_left_trunc_glyphs` and `pad_mode_line` (L2R), with the string
  `compute_stop_pos` padding bug fixed. The hscroll `move_it` skip and
  the mode-line callers remain.
- Phase 2m is done: `move_it_in_display_line_to` and
  `move_it_in_display_line` (L2R, no line numbers/bidi/composition),
  the `move_*` constants, `it-overflow-newline-into-fringe?`, and the
  hscroll skip in `display_string` wired through it. The larger
  `move_it_*` family (`move_it_to`, vertically/by-lines, `line_bottom_y`)
  remains.
- Phase 2n is done: `display_line`'s hscroll pre-pass through
  `move_it_in_display_line_to`, the `move_it`-owned `handle_line_prefix`
  branch, and the left-truncation block (`insert_left_trunc_glyphs` plus
  `truncated_on_left_p`). `move_it_past_eol`, `move_it_to` and the
  previous-line-start helpers (`back_to_previous_line_start`,
  `back_to_previous_visible_line_start`,
  `reseat_at_previous_visible_line_start`) are in, and so are the
  vertical movers (`move_it_vertically_backward`, `move_it_vertically`,
  `move_it_by_lines`, `line_bottom_y`, `default_line_pixel_height`),
  plus `start_display`, `partial_line_height`,
  `fast_move_it_horizontally` and `in_display_vector_p`, and the
  `pos_visible_p` prerequisites `window_hscroll_limited`,
  `string_from_display_spec` and
  `in_ellipses_for_invisible_text_p`, and `init_from_display_pos` (with
  its vector/plain-position tests). `init_to_row_start`/`init_to_row_end`
  are in too, with `<glyph-row>`'s `start`/`end` now `struct display_pos`
  records (`<display-pos>`). `pos_visible_p` is in behind the same
  spec-only `handle_display_spec` path, and `auto-hscroll-mode`'s
  `current-line` mode (`x_incr`) is carried in `init_iterator` and
  `display_line`, and `display_line`'s end-of-buffer row state follows
  the C (`row_text_area_empty`, `indicate_empty_line_p`,
  `exact_window_width_line_p`, the extend-face conditions). Switching the
  production row builder to the iterator remains, and with it the bridge
  `hscroll-window!` departing in favour of the C's `hscroll_window_tree`
  current-line trigger.
- Phase 2y is done: the production row builder is the display iterator.
  `display-window!` runs `start_display` + `display_line` per row and
  records `window_end_pos`/`window_end_vpos`; `compute_line_metrics`,
  terminal inclusive fill, row display positions and row containment
  follow the C; `next-single-char-property-change` gained its string
  branch; mouse-face edges are stops for the tree's row-face resolution.
  The bridge `build-row!`/`build-blank-row!`/`line-slice-glyphs*` are no
  longer called; geometry fallbacks still use `line-display-texts`,
  `%window-line-slices`, `row-metrics` until Phase 3. Phase 2 is
  complete; next is Phase 3 (`update_window`, scrolling, row reuse,
  `set_cursor_from_row`, start-position decision).
- Phase 3a is done: `BUF_COMPUTE_UNCHANGED`, `beg_unchanged`,
  `end_unchanged`, `unchanged_modified` and
  `overlay_unchanged_modified` are on `struct buffer_text` with the C's
  maintenance in `insdel.c`/`textprop.c`/`buffer.c`/`xdisp.c`
  (`buffer-text-compute-unchanged!`, the gap moves, inserts, deletes,
  `modify_text`, `modify_text_properties`, `modify_overlay`, and
  `mark_window_display_accurate_1`). Next in Phase 3:
  `update_window`/`update_window_line`/`update_text_area`, scrolling and
  row reuse, `set_cursor_from_row`, start-position decision.
- Phase 3b is done: `scrolling_window` and `scroll_run_hook` are ported
  (`<scroll-entry>`/`<scroll-run>`, top/bottom equal skip, unique
  anchors, run extension/sorting/overlap truncation, matrix assignment),
  `row-content-equal?` is the C's `row_equal_p` without the y test, and
  `scroll-window-bits!` is restored as a `dispnew` generic with the PGTK
  method (deferred run assignment gives a failed host copy a fallback
  draw-every-enabled-row path). `update-window!` follows the C order
  around it. Next in Phase 3: `update_text_area`/`update_window_line`,
  `try_window_reusing_current_matrix`, `try_window_id` +
  `find_last/first_unchanged`, `set_cursor_from_row` and the
  start-position decision.
- Phase 3c is done: `update_text_area`, `update_window_line` and
  `make_current` are ported; `update-window!` loops enabled desired rows
  through `update-window-line`, which skips equal glyphs and writes only
  changed stretches, applies the C's tail-clear rules and makes each
  row current. `write-glyphs!` takes an optional glyph START index on
  every backend; `%draw-row-decorations!` is shared by the full-row
  fallback and the partial update. Next in Phase 3:
  `try_window_reusing_current_matrix`, `try_window_id`, the
  `find_last/first_unchanged` helpers, `set_cursor_from_row`, and the
  start-position decision.
- Phase 3d is done: `rotate-matrix`, `increment-row-positions`/
  `increment-matrix-positions` (matrix.scm), `adjust-window-ends`,
  `find-last-row-displaying-text`, `row-containing-pos`,
  `find-last-unchanged-at-beg-row` and
  `find-first-unchanged-at-end-row` (xdisp.scm); `display-window!` and
  `window-end` use `adjust-window-ends`'s text-Z convention.
  `test/xdisp-reuse-test.scm` (25). Next in Phase 3:
  `set_cursor_from_row` with the window cursor state, then
  `try_window_reusing_current_matrix` and `try_window_id`, and the
  start-position decision.
- Phase 3e is done: `w->cursor` (`x`, `y`, `hpos`, `vpos`) is kept in the
  per-window slot vector; `set_cursor_from_row`, `cursor_row_p`,
  `string_buffer_position_lim`, `string_buffer_position`,
  `display_prop_string_p` and `single_display_spec_string_p` are ported;
  `display-line` calls `set_cursor_from_row` at the end of a row and
  `display-window!` sets `cursor.vpos = -1` before building rows, as
  `try_window` does. `test/xdisp-reuse-test.scm` grows the cursor tests.
  Next in Phase 3: `try_window_reusing_current_matrix` and `try_window_id`,
  then the start-position decision and posn/mouse geometry over the
  matrices.
- Phase 3f is done: `try-window-reusing-current-matrix` and
  `row-partially-visible-p` are ported, with `%finish-displayed-row!`
  factored out of `display-window!`; cursor x/y now share the matrices'
  frame-pixel coordinates. `test/xdisp-reuse-test.scm` is 53 assertions.
  Not yet wired into `display-window!`/`render!` (that is the
  start-position decision). Next: `try_window_id`.
- Phase 3g is done: `try-window-id` is ported with
  `%window-scroll-margin-pixels`, `%matrix-row-index` and the
  integer-end-row arm of `row-containing-pos`. It also fixed
  `increment-row-positions` to move `minpos`/`maxpos` and
  `update-window!` to clear the desired matrix at the end as
  `update_window` does; `mark-window-display-accurate-1` records
  `buffer`/`begv`/`zv`/tab/header flags on the current matrix.
  `test/xdisp-reuse-test.scm` is 76 assertions. Not yet wired into
  `display-window!`/`render!` (the start-position decision).
  Next: the start-position decision and posn/mouse geometry.
- Phase 3h is done: `display-window!` runs the start-position decision
  (`try-window-id`, `try-window-reusing-current-matrix`, else
  `try-window!` factored out of the old body), `render!` skips
  `update-window!` for `try_window_id`'s 1/2, and
  `mark-window-display-accurate-1` sets `window_end_valid` under the C
  condition. `with-current-buffer` wraps its body in a `parameterize` so
  Guile's `call/cc` re-entry keeps the buffer current. Phase 3 is
  complete except for the named departures (`try_cursor_movement`,
  window-start acceptability, posn/mouse geometry over matrices still
  pending under its own item). `test/xdisp-reuse-test.scm` is 83.
  Next: posn/mouse geometry over the matrices, then Phase 4 (draw path).
- Phase 3i is done: `pos-visible-in-window-p` is
  `Fpos_visible_in_window_p` over `pos-visible-p`;
  `coordinates-in-window`/`window-from-coordinates` are in `frame.scm`
  and `posn-at-x-y` uses them including margins; `buffer-posn-from-coords`
  is matrix-backed; `render!` paints the cursor from
  `window-cursor-vpos`/`-x`/`-y`/`-hpos`; and `try-cursor-movement` is
  ported and called for a valid matrix in `render!` (falling through to
  the full display path otherwise). Phase 3 is complete apart from the
  named departures (`window_start_acceptable_p`, full
  `cursor_row_fully_visible_p` preference arithmetic, bidi/line-number
  arms). `test/mouse-test.scm` 97, `tty-editor-test` 437,
  `xdisp-reuse-test` 83. Next: Phase 4 (draw path) - `draw_glyphs` /
  `draw_glyph_string` and the backend methods.
- Phase 4a is done: `<glyph-string>` and the draw face/overlap enums are
  in `glyph.scm`; `draw-glyph-string` is a `dispnew` generic;
  `fill-glyph-string`, `fill-stretch-glyph-string`,
  `set_glyph_string_background_width` and the ordinary left-to-right
  `draw-glyphs` are in `xdisp.scm`, with `test/xdisp-draw-test.scm`
  (11). Production still calls `write-glyphs!`. Next: backend
  `draw-glyph-string` methods (tty, Gtk), route production draw calls
  through `draw_glyphs`, then the deferred overhang/mouse-face/
  composition branches.
- Phase 4b is done: `glyph-string-glyph-range` is in `glyph.scm`;
  `term.scm`, `pgtk.scm` and `test-display.scm` implement
  `draw-glyph-string` as an adapter over their row run writer; and
  `update-text-area`/`draw-glyph-row!` call `draw_glyphs` in
  production. All display suites, pgtk pixel tests included, pass.
- Phase 4c is done: the tty and Gtk `draw-glyph-string` methods are
  direct painters of one glyph string (`tty_write_glyphs_1` and
  `pgtk_draw_glyph_string`'s background/character/stretch/underline
  subset), replacing the `write-glyphs!` adapters. Face decorations are
  in too: token fields for `:overline`/`:strike-through`/the normalized
  box spec, the `face-box` display generic, `IT_APPLY_FACE_BOX` metrics
  and overline margin in `produce_glyphs`, the iterator box-run flags,
  and the Gtk box/overline/strike-through painters. Named gaps in
  DEPARTURES.md's Phase 4c section: relief corners/overline scaling/box
  background inset, cursor/mouse/inverse draw modes, stipple/alpha,
  overhangs/images/compositions/bidi, and `notice_overwritten_cursor`.
  Next: `draw_glyphs`'s remaining branches (overhang lists, mouse-face
  switching, glyphless/composition) and the margin/fragment path.- Phase 4d is done: marginal areas draw from the row's margin glyph
  areas through `update_marginal_area` (`draw_glyphs` + area-aware
  `clear_end_of_line`), `marginal_area_string` reads margin glyphs for
  mouse position info, and the `<glyph-row>` margin-text carrier fields
  are removed. Named gaps left: the margin-face fill optimization of
  `extend_face_to_end_of_line`, overhang/mouse-face/glyphless branches,
  and synthesized fragment rows still using `write-glyphs!`.
