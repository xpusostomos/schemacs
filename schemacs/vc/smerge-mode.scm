(define-library (schemacs vc smerge-mode)
  ;; GNU Emacs's `lisp/vc/smerge-mode.el' (Emacs 31.1), ported whole in
  ;; the file's order: the conflict model (`smerge-match-conflict`,
  ;; `smerge-find-conflict`, `smerge-check`), the keep/kill/diff
  ;; commands, the combine pair, the refined change highlighting
  ;; (`smerge-refine' and the `smerge--refine-*' machinery), the
  ;; intelligent resolver (`smerge-resolve', `smerge-resolve-all'), the
  ;; context menu, `smerge-makeup-conflict', `smerge-ediff', the minor
  ;; mode, the navigation and `smerge-vc-next-conflict'.
  ;;
  ;; **Not carried**, each with what it waits on:
  ;;   * `smerge-batch-resolve`: it walks `command-line-args-left',
  ;;     which this tree's launcher (SRFI 37 `args-fold') does not
  ;;     expose. `noninteractive` is always `#f` here, so the function's
  ;;     reachable arm - its "only with -batch" error - is what a port
  ;;     would answer anyway.
  ;;   * `change-log-resolve-conflict` (add-log.el) is carried there,
  ;;     with `change-log-merge`, and Change Log mode installs it as its
  ;;     buffer's `smerge-resolve-function`.
  ;;   * `vc-find-conflicted-file' is `vc.el''s, not ported; the seam
  ;;     `*vc-find-conflicted-file-function*' signals by name.
  ;;
  ;; **Departures.**
  ;;
  ;;   * The three `define-obsolete-face-alias` forms are not carried
  ;;     (`smerge-mine`, `smerge-other`, `smerge-refined-change`): the
  ;;     macro is faces.el's and this tree has no face aliases. The
  ;;     refine code names `smerge-refined-changed', the face the alias
  ;;     resolves to in Emacs, so the visible face is the same.
  ;;   * `smerge-auto-leave`'s `(push (list 'apply 'smerge-mode 1)
  ;;     buffer-undo-list)` is not carried - this tree has no undo-list
  ;;     variable to push onto; the mode is still turned off.
  ;;   * `smerge-text-properties`' keymap is built from the tree's
  ;;     keymap object rather than read as `(keymap (down-mouse-3 . ...))'.
  ;;   * `smerge-resolve-function` is `defvar` in Emacs and modes
  ;;     `setq-local' it; here it is a buffer-local accessor pair over
  ;;     the starred global parameter `*smerge-resolve-function*'. A
  ;;     symbol value resolves through the command table, Emacs's
  ;;     `funcall' of a function symbol.
  ;;   * The refined change's `diff-command` calls pass `utf-8-emacs`'s
  ;;     word as nothing: `call-process` here does not consult
  ;;     `coding-system-for-read`, and `utf-8-emacs-unix` has no
  ;;     counterpart; the write side binds `utf-8-unix`.
  ;;   * `smerge-refine-shadow-cursor`'s overlay property
  ;;     `cursor-sensor-functions` holds a *list* of the function (this
  ;;     tree's cursor-sensor reads a list); Emacs stores the bare symbol.
  ;;   * Placement: the resolve and refine clusters are appended after
  ;;     the keep/diff commands, where Emacs has them before; and
  ;;     `smerge--refine-at-right-margin-p'/`-shadow-cursor' sit above
  ;;     the function that names the latter, where Emacs has them after.
  ;;   * `smerge-mode-menu` carries the items whose commands this file
  ;;     defines, in Emacs's order.
  ;;   * `diff-refine` (diff-mode's defcustom) is declared here so the
  ;;     mode and the navigation read a real option - a placement
  ;;     departure until `diff-mode.scm' lands.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    (only (guile) parameterize)
    (only (schemacs buffer) current-buffer *current-buffer* bufferp get-buffer
          get-buffer-create generate-new-buffer set!buffer-read-only
          buffer-file-name set-buffer-modified-p buffer-name erase-buffer
          with-current-buffer default-directory set!buffer-default-directory
          set-buffer-local-value! buffer-local-value remove-overlays
          overlays-at overlay-start overlay-end overlay-get overlay-put
          move-overlay make-overlay delete-overlay overlay-buffer
          *inhibit-read-only* *case-fold-search*
          major-mode buffer-modified-tick buffer-chars-modified-tick
          buffer-modified-p save-current-buffer set-buffer)
    (only (schemacs editfns) point point-min point-max goto-char insert message
          buffer-substring buffer-substring-no-properties delete-region
          line-beginning-position forward-line save-excursion
          insert-buffer-substring subst-char-in-region char-after eolp bolp
          line-end-position delete-and-extract-region mark-marker propertize
          eobp point-marker narrow-to-region save-restriction buffer-string)
    (only (schemacs search) looking-at re-search-forward re-search-backward
          string-match regexp-quote replace-match
          match-beginning match-end match-data set-match-data
          match-string match-string-no-properties)
    (only (schemacs files) write-region make-temp-file file-relative-name
          delete-file kill-buffer insert-file-contents save-buffer
          null-device)
    (only (schemacs fileio) expand-file-name file-name-nondirectory
          *write-region-inhibit-fsync*)
    (only (schemacs fns) mapcar concat nth gethash puthash make-hash-table
          hash-table-count sort nreverse)
    (only (schemacs data) aref /= string-to-number mod number-to-string)
    (only (schemacs textprop) remove-text-properties put-text-property
          get-text-property get-char-property
          next-single-char-property-change previous-single-char-property-change)
    (only (schemacs marker) move-marker copy-marker markerp marker-buffer
          marker-position)
    (only (schemacs subr) with-silent-modifications user-error add-hook
          with-temp-buffer car-safe replace-regexp-in-string event-end
          ignore-errors)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs core syntax-macros) while-e push)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs coding) *coding-system-for-write*)
    (only (schemacs syntax) skip-chars-forward skip-chars-backward)
    (only (schemacs simple) buffer-disable-undo buffer-enable-undo
          use-region-p atomic-change-group count-lines pop-mark mark
          *last-command* *this-command*)
    (only (schemacs cmds) beginning-of-line forward-char delete-char)
    (only (schemacs newcomment) comment-search-forward comment-forward
          comment-enter-backward comment-only-p)
    (only (schemacs syntax) syntax-ppss forward-comment)
    (only (schemacs callproc) call-process-region)
    (only (schemacs keyboard) *unread-command-events* sit-for)
    (only (schemacs mouse) posn-set-point)
    (only (schemacs menu-bar) popup-menu)
    (only (schemacs vc diff) *diff-command* *diff-switches*
          diff-check-labels *diff-mode-function*)
    (only (schemacs frame) window-buffer window-parameter
          set-window-parameter window-point)
    (only (schemacs window) current-window-configuration
          set-window-configuration display-buffer with-selected-window)
    (only (schemacs xdisp) posn-at-point string-pixel-width
          window-text-pixel-size)
    (only (schemacs command) define-command prefix-numeric-value
          *last-command-event* current-prefix-arg uarg->integer)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs faces) defface face-equal face-differs-from-default-p)
    (only (schemacs character) *tab-width*)
    (only (schemacs core cursor-sensor) cursor-sensor-mode)
    (only (schemacs font-lock) font-lock-add-keywords
          font-lock-remove-keywords font-lock-fontify-region
          font-lock-mode-on?)
    (only (schemacs textmodes paragraphs) paragraph-separate
          set!paragraph-separate)
    (only (schemacs core easy-mmode) define-minor-mode
          easy-mmode-define-navigation)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs subr) kbd)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs vc ediff-init) ediff-quit-hook ediff-buffer-A
          ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer)
    (only (schemacs vc ediff) ediff-merge-buffers
          ediff-merge-buffers-with-ancestor)
    (only (schemacs vc ediff-util) ediff-cleanup-mess)
    (only (schemacs callproc) call-process)
    (only (schemacs command) command-record-named command-procedure))
  (export smerge-begin-re smerge-end-re smerge-base-re smerge-lower-re
          smerge-match-names smerge-match-conflict smerge-find-conflict
          smerge-check smerge-ensure-match smerge-auto-leave
          smerge-keep-all smerge-keep-n smerge-keep-base smerge-keep-lower
          smerge-keep-upper smerge-keep-current smerge-kill-current
          smerge-combine-with-next smerge-auto-combine
          smerge-diff-base-upper smerge-diff-base-lower
          smerge-diff-upper-lower smerge-diff smerge-ediff
          smerge-mode smerge-mode-variable smerge-mode-map
          smerge-basic-map smerge-next
          smerge-prev smerge-start-session smerge-remove-props
          *smerge-auto-leave* smerge-upper-face smerge-lower-face
          smerge-base-face smerge-markers-face *diff-refine*
          smerge-check-cache set!smerge-check-cache
          smerge-conflict-style set!smerge-conflict-style
          smerge-ediff-windows set!smerge-ediff-windows
          smerge-ediff-buf set!smerge-ediff-buf
          smerge-refine-forward-function
          *smerge-refine-ignore-whitespace*
          smerge-refine-weight-hack smerge--refine-forward
          smerge--refine-long-words smerge--refine-chopup-region
          smerge--refine-highlight-change smerge-refine-shadow-cursor
          smerge--refine-prepare-regions smerge-refine-regions
          smerge-refine smerge-refine-exchange-point smerge-swap
          smerge-extend
          smerge-resolve--normalize-re *smerge-resolve-function*
          smerge-resolve-function set!smerge-resolve-function
          smerge-apply-resolution-patch smerge-resolve--extract-comment
          smerge-resolve--normalize smerge-resolve smerge-resolve-all
          smerge-text-properties smerge-context-menu
          smerge-popup-context-menu smerge-makeup-conflict
          *smerge-change-buffer-confirm* *vc-find-conflicted-file-function*
          smerge-vc-next-conflict)
  (begin
    (defgroup smerge ()
      "Minor mode to highlight and resolve diff3 conflicts."
      :group 'tools
      :prefix "smerge-")

    (define-custom *smerge-diff-buffer-name* "*vc-diff*"
      "Buffer name to use for displaying diffs."
      :type '(choice
              (const "*vc-diff*")
              (const "*cvs-diff*")
              (const "*smerge-diff*")
              string))

    (define-custom *smerge-diff-switches*
      (append (list "-d" "-b")
              (if (list? (*diff-switches*))
                  (*diff-switches*)
                  (list (*diff-switches*))))
      "A list of strings specifying switches to be passed to diff.
Used in `smerge-diff-base-upper' and related functions."
      :type '(repeat string))

    (define-custom *smerge-auto-leave* #t
      "Non-nil means to leave `smerge-mode' when the last conflict is resolved."
      :type 'boolean)

    ;; `diff-refine` is `diff-mode.el`'s defcustom (`diff-mode.el:103'),
    ;; declared here until diff-mode.scm lands (see the header).
    (define-custom *diff-refine* 'font-lock
      "If non-nil, highlight non-selected changes as well.
This has no effect on the selected changes (which are always refined)."
      :type '(choice (const :tag "Refine using font-lock" font-lock)
                     (const :tag "Refine using highlighting" highlight)
                     (const :tag "Don't refine" nil)))

    (defface 'smerge-upper
      '((((class color) (min-colors 88) (background light))
         :background "#ffdddd" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#553333" :extend #t)
        (((class color))
         :foreground "red" :extend #t))
      "Face for the `upper' version of a conflict.")
    (define smerge-upper-face 'smerge-upper)

    (defface 'smerge-lower
      '((((class color) (min-colors 88) (background light))
         :background "#ddffdd" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#335533" :extend #t)
        (((class color))
         :foreground "green" :extend #t))
      "Face for the `lower' version of a conflict.")
    (define smerge-lower-face 'smerge-lower)

    (defface 'smerge-base
      '((((class color) (min-colors 88) (background light))
         :background "#ffffaa" :extend #t)
        (((class color) (min-colors 88) (background dark))
         :background "#888833" :extend #t)
        (((class color))
         :foreground "yellow" :extend #t))
      "Face for the base code.")
    (define smerge-base-face 'smerge-base)

    (defface 'smerge-markers
      '((((background light))
         (:background "grey85" :extend #t))
        (((background dark))
         (:background "grey30" :extend #t)))
      "Face for the conflict markers.")
    (define smerge-markers-face 'smerge-markers)

    (defface 'smerge-refined-changed
      '((t nil))
      "Face used for char-based changes shown by `smerge-refine'.")

    (defface 'smerge-refined-removed
      '((default :inherit smerge-refined-changed)
        (((class color) (min-colors 88) (background light))
         :background "#ffbbbb")
        (((class color) (min-colors 88) (background dark))
         :background "#882222")
        (t :inverse-video #t))
      "Face used for removed characters shown by `smerge-refine'."
      ':version "24.3")

    (defface 'smerge-refined-added
      '((default :inherit smerge-refined-changed)
        (((class color) (min-colors 88) (background light))
         :background "#aaffaa")
        (((class color) (min-colors 88) (background dark))
         :background "#228822")
        (t :inverse-video #t))
      "Face used for added characters shown by `smerge-refine'."
      ':version "24.3")

    ;;----------------------------------------------------------------
    ;; The conflict patterns and the maps
    ;;----------------------------------------------------------------
    (define smerge-begin-re "^<<<<<<< \\(.*\\)\n")
    (define smerge-end-re "^>>>>>>> \\(.*\\)\n")
    (define smerge-base-re "^||||||| \\(.*\\)\n")
    (define smerge-lower-re "^=======\n")

    (define smerge-match-names (vector "conflict" "upper" "base" "lower"))

    (define-custom *smerge-command-prefix* "\\C-c^"
      "Prefix for `smerge-mode' commands."
      :type '(choice (const :tag "ESC" "\\e")
                     (const :tag "C-c ^" "\\C-c^")
                     (const :tag "none" "")
                     string))

    (define smerge-basic-map (make-sparse-keymap "SMerge"))
    (define-key smerge-basic-map (kbd "n") 'smerge-next)
    (define-key smerge-basic-map (kbd "p") 'smerge-prev)
    (define-key smerge-basic-map (kbd "r") 'smerge-resolve)
    (define-key smerge-basic-map (kbd "a") 'smerge-keep-all)
    (define-key smerge-basic-map (kbd "b") 'smerge-keep-base)
    (define-key smerge-basic-map (kbd "o") 'smerge-keep-lower)
    (define-key smerge-basic-map (kbd "l") 'smerge-keep-lower)
    (define-key smerge-basic-map (kbd "m") 'smerge-keep-upper)
    (define-key smerge-basic-map (kbd "u") 'smerge-keep-upper)
    (define-key smerge-basic-map (kbd "E") 'smerge-ediff)
    (define-key smerge-basic-map (kbd "C") 'smerge-combine-with-next)
    (define-key smerge-basic-map (kbd "R") 'smerge-refine)
    (define-key smerge-basic-map (kbd "C-m") 'smerge-keep-current)
    (let ((sub (make-sparse-keymap "Diff")))
      (define-key sub (kbd "<") (cons "base-upper" 'smerge-diff-base-upper))
      (define-key sub (kbd ">") (cons "base-lower" 'smerge-diff-base-lower))
      (define-key sub (kbd "=") (cons "upper-lower" 'smerge-diff-upper-lower))
      (define-key smerge-basic-map (kbd "=") sub))

    (define smerge-repeat-map (make-sparse-keymap "SMerge repeats"))
    (define-key smerge-repeat-map (kbd "n") 'smerge-next)
    (define-key smerge-repeat-map (kbd "p") 'smerge-prev)
    (define-key smerge-repeat-map (kbd "r") 'smerge-resolve)
    (define-key smerge-repeat-map (kbd "a") 'smerge-keep-all)
    (define-key smerge-repeat-map (kbd "b") 'smerge-keep-base)
    (define-key smerge-repeat-map (kbd "o") 'smerge-keep-lower)
    (define-key smerge-repeat-map (kbd "l") 'smerge-keep-lower)
    (define-key smerge-repeat-map (kbd "m") 'smerge-keep-upper)
    (define-key smerge-repeat-map (kbd "u") 'smerge-keep-upper)
    (define-key smerge-repeat-map (kbd "C") 'smerge-combine-with-next)
    (define-key smerge-repeat-map (kbd "R") 'smerge-refine)
    (define-key smerge-repeat-map (kbd "C-m") 'smerge-keep-current)
    (define-key smerge-repeat-map (kbd "<") 'smerge-diff-base-upper)
    (define-key smerge-repeat-map (kbd ">") 'smerge-diff-base-lower)
    (define-key smerge-repeat-map (kbd "=") 'smerge-diff-upper-lower)

    (define smerge-mode-map (make-sparse-keymap "SMerge mode"))
    (define-key smerge-mode-map (kbd "C-c ^") smerge-basic-map)

    ;; `defvar-local`s (`smerge-check-cache`, `smerge-conflict-style`,
    ;; `smerge-ediff-windows`, `smerge-ediff-buf`) as the tree's
    ;; accessor pairs over buffer slots.
    (define (%smerge-local key default)
      (buffer-local-value (current-buffer) key default))
    (define (%set-smerge-local! key value)
      (set-buffer-local-value! (current-buffer) key value))
    (define (smerge-check-cache) (%smerge-local 'smerge-check-cache #f))
    (define (set!smerge-check-cache v) (%set-smerge-local! 'smerge-check-cache v))
    (define (smerge-conflict-style) (%smerge-local 'smerge-conflict-style #f))
    (define (set!smerge-conflict-style v)
      (%set-smerge-local! 'smerge-conflict-style v))
    (define (smerge-ediff-windows) (%smerge-local 'smerge-ediff-windows #f))
    (define (set!smerge-ediff-windows v)
      (%set-smerge-local! 'smerge-ediff-windows v))
    (define (smerge-ediff-buf) (%smerge-local 'smerge-ediff-buf #f))
    (define (set!smerge-ediff-buf v) (%set-smerge-local! 'smerge-ediff-buf v))

    (define (smerge-check n)
      (guard (e (else #f))
        (let ((state (cons (point) (buffer-modified-tick)))
              (cache (smerge-check-cache)))
          (if (not (and (pair? cache) (equal? (cdr cache) state)))
              (begin
                (smerge-match-conflict)
                (set!smerge-check-cache
                 (cons (match-data) state))))
          (nth (* 2 n) (car (smerge-check-cache))))))

    (easy-menu-define smerge-mode-menu smerge-mode-map
      "Menu for `smerge-mode'."
      '("SMerge"
        #("Next" smerge-next :help "Go to next conflict")
        #("Previous" smerge-prev :help "Go to previous conflict")
        "--"
        #("Keep All" smerge-keep-all :help "Keep all three versions"
          :active (smerge-check 1))
        #("Keep Current" smerge-keep-current
          :help "Use current (at point) version"
          :active (and (smerge-check 1) (> (smerge-get-current) 0)))
        "--"
        #("Revert to Base" smerge-keep-base :help "Revert to base version"
          :active (smerge-check 2))
        #("Keep Upper" smerge-keep-upper :help "Keep `upper' version"
          :active (smerge-check 1))
        #("Keep Lower" smerge-keep-lower :help "Keep `lower' version"
          :active (smerge-check 3))
        "--"
        #("Diff Base/Upper" smerge-diff-base-upper
          :help "Diff `base' and `upper' for current conflict"
          :active (smerge-check 2))
        #("Diff Base/Lower" smerge-diff-base-lower
          :help "Diff `base' and `lower' for current conflict"
          :active (smerge-check 2))
        #("Diff Upper/Lower" smerge-diff-upper-lower
          :help "Diff `upper' and `lower' for current conflict"
          :active (smerge-check 1))
        "--"
        #("Invoke Ediff" smerge-ediff
          :help "Use Ediff to resolve the conflicts"
          :active (smerge-check 1))
        #("Refine" smerge-refine
          :help "Highlight different words of the conflict"
          :active (smerge-check 1))
        #("Auto Resolve" smerge-resolve
          :help "Try auto-resolution heuristics"
          :active (smerge-check 1))
        #("Combine" smerge-combine-with-next
          :help "Combine current conflict with next"
          :active (smerge-check 1))))

    (define smerge-font-lock-keywords
      ;; Emacs stores the *symbol* `smerge-find-conflict' and `funcall's
      ;; it through the obarray; a value here is the procedure itself,
      ;; and the lambda defers the forward reference (the function is
      ;; defined further down the file, as in Emacs).
      (list (list (lambda (limit) (smerge-find-conflict limit))
                  (list 1 'smerge-upper-face 'prepend #t)
                  (list 2 'smerge-base-face 'prepend #t)
                  (list 3 'smerge-lower-face 'prepend #t)
                  (list 0 'smerge-markers-face 'keep)
                  (list 4 #f #t #t)
                  (list 5 #f #t #t))))
    ;; ^ `(defconst smerge-font-lock-keywords ...)' (`:260'): the
    ;; keyword list's `smerge-find-conflict` entry is a function, and the
    ;; faces are the *variables* above, as the C's data has them.

    ;; Define smerge-next and smerge-prev (`:287').
    (easy-mmode-define-navigation
      smerge smerge-begin-re "conflict" #f #f
      ;; `(if diff-refine (condition-case nil (smerge-refine) (error nil)))'
      ;; - the C's body, run after the move.
      (if (*diff-refine*)
          (guard (e (else #f)) (smerge-refine))))

    (define (smerge-ensure-match n)
      (if (not (match-end n))
          (error "No `~a'" (aref smerge-match-names n))))

    (define (smerge-auto-leave)
      (when (and (*smerge-auto-leave*)
                 (save-excursion (goto-char (point-min))
                                 (not (re-search-forward smerge-begin-re #f #t))))
        ;; "(push (list 'apply 'smerge-mode 1) buffer-undo-list)" is not
        ;; carried - there is no undo-list variable here (see the header).
        (smerge-mode -1)))

    (define-command (smerge-keep-all)
      "Concatenate all versions."
      (interactive '())
      (smerge-match-conflict)
      (let ((mb2 (or (match-beginning 2) (point-max)))
            (me2 (or (match-end 2) (point-min))))
        (delete-region (match-end 3) (match-end 0))
        (delete-region (max me2 (match-end 1)) (match-beginning 3))
        (if (and (match-end 2) (/= (match-end 1) (match-end 3)))
            (delete-region (match-end 1) (match-beginning 2)))
        (delete-region (match-beginning 0) (min (match-beginning 1) mb2))
        (smerge-auto-leave)))

    (define (smerge-keep-n n)
      (smerge-remove-props (match-beginning 0) (match-end 0))
      ;; We used to use replace-match, but that did not preserve markers
      ;; so well.
      (delete-region (match-end n) (match-end 0))
      (delete-region (match-beginning 0) (match-beginning n)))

    (define-command (smerge-combine-with-next)
      "Combine the current conflict with the next one."
      (interactive '())
      ;; `smerge-auto-combine' relies on the finish position (at the
      ;; beginning of the closing marker).
      (smerge-match-conflict)
      (let ((ends '()))
        (for-each
         (lambda (i)
           (set! ends (cons (if (match-end i)
                                (copy-marker (match-end i) #t)
                                #f)
                            ends)))
         '(3 2 1 0))
        (set! ends (apply vector ends))
        (goto-char (aref ends 0))
        (if (not (re-search-forward smerge-begin-re #f #t))
            (error "No next conflict")
            (begin
              (smerge-match-conflict)
              (let ((md (mapcar (lambda (m) (if m (copy-marker m) #f))
                                (match-data))))
                ;; First copy the in-between text in each alternative.
                (for-each
                 (lambda (i)
                   (if (aref ends i)
                       (begin
                         (goto-char (aref ends i))
                         (insert-buffer-substring (current-buffer)
                                                  (aref ends 0) (car md)))))
                 '(1 2 3))
                (delete-region (aref ends 0) (car md))
                ;; Then move the second conflict's alternatives into the
                ;; first.
                (for-each
                 (lambda (i)
                   (set-match-data md)
                   (if (and (aref ends i) (match-end i))
                       (begin
                         (goto-char (aref ends i))
                         (insert-buffer-substring (current-buffer)
                                                  (match-beginning i)
                                                  (match-end i)))))
                 '(1 2 3))
                (delete-region (car md) (cadr md))
                ;; Free the markers.
                (for-each (lambda (m) (if m (move-marker m #f))) md)
                (for-each (lambda (m) (if m (move-marker m #f)))
                          (vector->list ends)))))))

    (define-custom *smerge-auto-combine-max-separation* 2
      "Max number of lines between conflicts that should be combined."
      :type 'integer)

    (define-command (smerge-auto-combine)
      "Automatically combine conflicts that are near each other."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        (while-e (smerge-find-conflict)
          ;; 2 is 1 (default) + 1 (the begin markers).
          (while-e (save-excursion
                   (smerge-find-conflict
                    (line-beginning-position
                     (+ 2 (*smerge-auto-combine-max-separation*)))))
            (forward-line -1)           ; Go back inside the conflict.
            (smerge-combine-with-next)
            (forward-line 1)))))        ; Move past the end of the conflict.

    (define smerge-text-properties
      (list 'help-echo "merge conflict: mouse-3 shows a menu"))
    ;; ^ the C's list less its `keymap` entry (the popup context menu,
    ;; refine tranche); see the header.

    (define (smerge-remove-props beg end)
      (remove-overlays beg end 'smerge 'refine)
      (remove-overlays beg end 'smerge 'conflict)
      ;; ... overlay-based now, and the fontified property must be
      ;; dropped so jit-lock recolours (the C's note).
      (with-silent-modifications
        (remove-text-properties beg end (list 'fontified #f))))

    (define-command (smerge-keep-base)
      "Revert to the base version."
      (interactive '())
      (smerge-match-conflict)
      (smerge-ensure-match 2)
      (smerge-keep-n 2)
      (smerge-auto-leave))

    (define-command (smerge-keep-lower)
      "Keep the \"lower\" version of a merge conflict.
In a conflict that looks like:
  <<<<<<<
  UUU
  =======
  LLL
  >>>>>>>
this keeps \"LLL\"."
      (interactive '())
      (smerge-match-conflict)
      (smerge-keep-n 3)
      (smerge-auto-leave))

    (define-obsolete-function-alias smerge-keep-other smerge-keep-lower "26.1")

    (define-command (smerge-keep-upper)
      "Keep the \"upper\" version of a merge conflict.
In a conflict that looks like:
  <<<<<<<
  UUU
  =======
  LLL
  >>>>>>>
this keeps \"UUU\"."
      (interactive '())
      (smerge-match-conflict)
      (smerge-keep-n 1)
      (smerge-auto-leave))

    (define-obsolete-function-alias smerge-keep-mine smerge-keep-upper "26.1")

    (define (smerge-get-current)
      (let ((i 3))
        (while-e (or (not (match-end i))
                   (< (point) (match-beginning i))
                   (> (point) (match-end i)))
          (set! i (- i 1)))
        i))

    (define-command (smerge-keep-current)
      "Use the current (under the cursor) version."
      (interactive '())
      (smerge-match-conflict)
      (let ((i (smerge-get-current)))
        (if (<= i 0)
            (error "Not inside a version")
            (begin
              (smerge-keep-n i)
              (smerge-auto-leave)))))

    (define-command (smerge-kill-current)
      "Remove the current (under the cursor) version."
      (interactive '())
      (smerge-match-conflict)
      (let ((i (smerge-get-current)))
        (if (<= i 0)
            (error "Not inside a version")
            (let ((left '()))
              (for-each
               (lambda (n)
                 (if (and (match-end n) (/= (match-end n) (match-end i)))
                     (set! left (cons n left))))
               '(3 2 1))
              (if (and (pair? left) (pair? (cdr left))
                       (/= (match-end (car left))
                           (match-end (cadr left))))
                  #f ; "We don't know how to do that." - Emacs dings
                  (begin
                    (smerge-keep-n (car left))
                    (smerge-auto-leave)))))))

    (define-command (smerge-diff-base-upper)
      "Diff `base' and `upper' version in current conflict region."
      (interactive '())
      (smerge-diff 2 1))

    (define-obsolete-function-alias smerge-diff-base-mine
      smerge-diff-base-upper "26.1")

    (define-command (smerge-diff-base-lower)
      "Diff `base' and `lower' version in current conflict region."
      (interactive '())
      (smerge-diff 2 3))

    (define-obsolete-function-alias smerge-diff-base-other
      smerge-diff-base-lower "26.1")

    (define-command (smerge-diff-upper-lower)
      "Diff `upper' and `lower' version in current conflict region."
      (interactive '())
      (smerge-diff 1 3))

    (define-obsolete-function-alias smerge-diff-mine-other
      smerge-diff-upper-lower "26.1")

    (define (smerge-diff n1 n2)
      (smerge-match-conflict)
      (smerge-ensure-match n1)
      (smerge-ensure-match n2)
      (let ((name1 (aref smerge-match-names n1))
            (name2 (aref smerge-match-names n2))
            ;; Read them before the match-data gets clobbered.
            (beg1 (match-beginning n1))
            (end1 (match-end n1))
            (beg2 (match-beginning n2))
            (end2 (match-end n2))
            (file1 (make-temp-file "smerge1"))
            (file2 (make-temp-file "smerge2"))
            (dir (default-directory))
            (file (if (buffer-file-name)
                      (file-relative-name (buffer-file-name))
                      "")))
        (write-region beg1 end1 file1 #f 'nomessage)
        (write-region beg2 end2 file2 #f 'nomessage)
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (save-current-buffer
             (lambda ()
              (let ((buffer (get-buffer (*smerge-diff-buffer-name*))))
                (if buffer
                    (set-buffer buffer)
                    (begin
                      (set-buffer (get-buffer-create
                                   (*smerge-diff-buffer-name*)))
                      (set!buffer-read-only (current-buffer) #t))))
              (set!buffer-default-directory (current-buffer) dir)
              (parameterize ((*inhibit-read-only* #t))
                (erase-buffer)
                (let ((status
                       (apply call-process (*diff-command*) #f #t #f
                              (append (*smerge-diff-switches*)
                                      (if (diff-check-labels)
                                          (list "--label"
                                                (concat name1 "/" file)
                                                "--label"
                                                (concat name2 "/" file))
                                          '())
                                      (list file1 file2)))))
                  (if (eqv? status 0) (insert "No differences found.\n"))))
              (goto-char (point-min))
              ((*diff-mode-function*))
              (display-buffer (current-buffer) #t))))
          (lambda ()
            (delete-file file1)
            (delete-file file2)))))

    (define (smerge-match-conflict)
      ;; "Get info about the conflict. Puts the info in the `match-data'.
      ;; ... An error is raised if not inside a conflict."
      (save-excursion
        (guard (e (else (user-error "Point not in conflict region")))
          (let* ((orig-point (point))
                 (start #f) (upper-start #f) (filename #f)
                 (lower-end #f) (end #f) (upper-end #f) (lower-start #f)
                 (base-start #f) (base-end #f))
            (forward-line 1)
            (re-search-backward smerge-begin-re)
            (set! start (match-beginning 0))
            (set! upper-start (match-end 0))
            (set! filename (or (match-string-no-properties 1) ""))
            (re-search-forward smerge-end-re)
            (if (< (match-end 0) orig-point)
                ;; Point is not within the conflict we found, so this
                ;; conflict is not ours.
                (error "Point not in conflict region"))
            (set! lower-end (match-beginning 0))
            (set! end (match-end 0))
            (re-search-backward smerge-lower-re start)
            (set! upper-end (match-beginning 0))
            (set! lower-start (match-end 0))
            ;; handle the various conflict styles
            (cond
             ((save-excursion
                (goto-char upper-start)
                (re-search-forward smerge-begin-re end #t))
              ;; There's a nested conflict ...
              (error "There is a nested conflict"))
             ((re-search-backward smerge-base-re start #t)
              ;; a 3-parts conflict
              (set!smerge-conflict-style 'diff3-A)
              (set! base-end upper-end)
              (set! upper-end (match-beginning 0))
              (set! base-start (match-end 0)))
             ((string=? filename
                        (file-name-nondirectory (or (buffer-file-name) "")))
              ;; a 2-parts conflict
              (set!smerge-conflict-style 'diff3-E))
             ((and (not base-start)
                   (or (eq? (smerge-conflict-style) 'diff3-A)
                       (equal? filename "ANCESTOR")
                       (string-match "\\`[.0-9]+\\'" filename)))
              ;; a same-diff conflict
              (set! base-start upper-start)
              (set! base-end upper-end)
              (set! upper-start lower-start)
              (set! upper-end lower-end)))
            (set-match-data (list start end
                                  upper-start upper-end
                                  base-start base-end
                                  lower-start lower-end
                                  (if base-start (- base-start 1) #f)
                                  base-start
                                  (- lower-start 1) lower-start))
            #t))))

    (define (smerge-conflict-overlay pos)
      ;; "Return the conflict overlay at POS if any."
      (let ((ols (overlays-at pos))
            (conflict #f))
        (for-each
         (lambda (ol)
           (if (and (eq? (overlay-get ol 'smerge) 'conflict)
                    (> (overlay-end ol) pos))
               (set! conflict ol)))
         ols)
        conflict))

    (define (smerge-find-conflict . rest)
      ;; "Find and match a conflict region. Intended as a font-lock
      ;; MATCHER. ... Point is moved to the end of the conflict."
      (let ((limit (and (pair? rest) (car rest)))
            (found #f)
            (pos (point))
            (conflict #f))
        ;; First check to see if point is already inside a conflict,
        ;; using the conflict overlays.
        (while-e (and (not found)
                    (begin
                      (set! conflict (smerge-conflict-overlay pos))
                      conflict))
          ;; Check the overlay's validity and kill it if it's out of date.
          (guard (e (else
                     (smerge-remove-props (overlay-start conflict)
                                          (overlay-end conflict))
                     (goto-char pos)))
            (goto-char (overlay-start conflict))
            (smerge-match-conflict)
            (goto-char (match-end 0))
            (if (<= (point) pos)
                (error "Matching backward!")
                (set! found #t))))
        ;; If we're not already inside a conflict, look for the next
        ;; conflict and add/update its overlay.
        (while-e (and (not found)
                    (re-search-forward smerge-begin-re limit #t))
          (guard (e (else #f))
            (smerge-match-conflict)
            (goto-char (match-end 0))
            (let ((conflict (smerge-conflict-overlay (- (point) 1))))
              (if conflict
                  ;; Update its location, just in case it got messed up.
                  (move-overlay conflict (match-beginning 0) (match-end 0))
                  (begin
                    (set! conflict
                          (make-overlay (match-beginning 0) (match-end 0)
                                        #f 'front-advance #f))
                    (overlay-put conflict 'evaporate #t)
                    (overlay-put conflict 'smerge 'conflict)
                    (let ((props smerge-text-properties))
                      (while-e (pair? props)
                        (overlay-put conflict (car props) (cadr props))
                        (set! props (cddr props)))))))
            (set! found #t)))
        found))

    (define (%smerge-call-major-mode mode)
      ;; Emacs's `(funcall mode)': the mode is a symbol, whose command
      ;; this tree finds through the command table.
      (let ((rec (command-record-named (symbol->string mode))))
        (if rec ((command-procedure rec)))))

    (define (smerge--get-marker regexp default)
      (save-excursion
        (goto-char (point-min))
        (if (and (re-search-forward regexp #f #t)
                 (> (match-end 1) (match-beginning 1)))
            (concat default "=" (match-string-no-properties 1))
            default)))

    ;; `smerge-ediff' (`smerge-mode.el:1572')
    (define-command (smerge-ediff . rest)
      "Invoke ediff to resolve the conflicts.
NAME-UPPER, NAME-LOWER, and NAME-BASE, if non-nil, are used for the
buffer names."
      (interactive '())
      (let* ((name-upper (and (pair? rest) (car rest)))
             (name-lower (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (name-base (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)) (car (cddr rest))))
             (buf (current-buffer))
             (mode (major-mode))
             (config (current-window-configuration))
             (filename (file-name-nondirectory (or (buffer-file-name) "-")))
             (upper (generate-new-buffer
                     (or name-upper
                         (concat "*" filename " "
                                 (smerge--get-marker smerge-begin-re "UPPER")
                                 "*"))))
             (lower (generate-new-buffer
                     (or name-lower
                         (concat "*" filename " "
                                 (smerge--get-marker smerge-end-re "LOWER")
                                 "*"))))
             (base #f))
        (with-current-buffer upper
          (buffer-disable-undo (current-buffer))
          (insert-buffer-substring buf)
          (goto-char (point-min))
          (while-e (smerge-find-conflict)
            (if (match-beginning 2) (set! base #t))
            (smerge-keep-n 1))
          (buffer-enable-undo (current-buffer))
          (set-buffer-modified-p #f)
          (%smerge-call-major-mode mode))

        (with-current-buffer lower
          (buffer-disable-undo (current-buffer))
          (insert-buffer-substring buf)
          (goto-char (point-min))
          (while-e (smerge-find-conflict)
            (smerge-keep-n 3))
          (buffer-enable-undo (current-buffer))
          (set-buffer-modified-p #f)
          (%smerge-call-major-mode mode))

        (if base
            (begin
              (set! base (generate-new-buffer
                          (or name-base
                              (concat "*" filename " "
                                      (smerge--get-marker smerge-base-re
                                                          "BASE")
                                      "*"))))
              (with-current-buffer base
                (buffer-disable-undo (current-buffer))
                (insert-buffer-substring buf)
                (goto-char (point-min))
                (while-e (smerge-find-conflict)
                  (if (match-end 2)
                      (smerge-keep-n 2)
                      (delete-region (match-beginning 0) (match-end 0))))
                (buffer-enable-undo (current-buffer))
                (set-buffer-modified-p #f)
                (%smerge-call-major-mode mode))))

        ;; the rest of the code is inspired from vc.el
        ;; Fire up ediff.
        (set-buffer
         (if base
             (ediff-merge-buffers-with-ancestor upper lower base)
             (ediff-merge-buffers upper lower)))

        ;; Ediff is now set up, and we are in the control buffer.
        ;; Do a few further adjustments and take precautions for exit.
        (set!smerge-ediff-windows config)
        (set!smerge-ediff-buf buf)
        (add-hook
         ediff-quit-hook
         (lambda ()
           (let ((buffer-A (ediff-buffer-A))
                 (buffer-B (ediff-buffer-B))
                 (buffer-C (ediff-buffer-C))
                 (buffer-Ancestor (ediff-ancestor-buffer))
                 (buf (smerge-ediff-buf))
                 (windows (smerge-ediff-windows)))
             (ediff-cleanup-mess)
             (with-current-buffer buf
               (erase-buffer)
               (insert-buffer-substring buffer-C)
               (kill-buffer buffer-A)
               (kill-buffer buffer-B)
               (kill-buffer buffer-C)
               (if (bufferp buffer-Ancestor)
                   (kill-buffer buffer-Ancestor))
               (set-window-configuration windows)
               (message
                "Conflict resolution finished; you may save the buffer"))))
         #f #t)
        (message "Please resolve conflicts now; exit ediff when done")))

    (define smerge-parsep-re
      (concat smerge-begin-re "\\|" smerge-end-re "\\|"
              smerge-base-re "\\|" smerge-lower-re "\\|"))

    ;; "The real definition comes later" - the minor mode, `:keymap'
    ;; taken from `smerge-mode-map' as the macro's auto-detection does.
    (define-minor-mode smerge-mode
      "Minor mode to simplify editing output from the diff3 program.

\\{smerge-mode-map}"
      :group 'smerge :lighter " SMerge"
      (if (font-lock-mode-on?)
          (save-excursion
            (if (smerge-mode-variable)
                (font-lock-add-keywords #f smerge-font-lock-keywords 'append)
                (font-lock-remove-keywords #f smerge-font-lock-keywords))
            (goto-char (point-min))
            (while-e (smerge-find-conflict)
              (save-excursion
                (guard (e (else #f)) ; "Those things do happen, occasionally."
                  (font-lock-fontify-region
                   (match-beginning 0) (match-end 0) #f))))))
      (if (string-match (regexp-quote smerge-parsep-re) (paragraph-separate))
          (if (not (smerge-mode-variable))
              (set!paragraph-separate
               (replace-match "" #t #t (paragraph-separate))))
          (if (smerge-mode-variable)
              (set!paragraph-separate
               (concat smerge-parsep-re (paragraph-separate)))))
      (if (not (smerge-mode-variable))
          (smerge-remove-props (point-min) (point-max))))

    ;; `smerge-start-session' (`:1726')
    (define-command (smerge-start-session . rest)
      "Turn on `smerge-mode' and move point to first conflict marker.
If no conflict maker is found, turn off `smerge-mode'."
      (interactive "p")
      (let ((interactively (and (pair? rest) (car rest))))
        (if (or (not (smerge-mode-variable)) interactively)
            (begin
              (smerge-mode 1)
              (guard (e (else (smerge-auto-leave)))
                (if (not (looking-at smerge-begin-re))
                    (smerge-next)))))))
    
    ;;----------------------------------------------------------------
    ;; Refined change highlighting (`smerge-mode.el:935'-`:1503')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement**: appended after this file's diff commands, where
    ;; Emacs has the refine cluster *before* them; the tranche order put
    ;; the keep/diff commands in first. `smerge--refine-at-right-margin-p'
    ;; and `smerge--refine-shadow-cursor' sit above
    ;; `smerge--refine-set-overlay-props', which names the latter - a
    ;; Scheme value is the procedure itself, not a symbol to resolve.
    ;;
    ;; **`smerge-refined-change`**: Emacs defines the face as
    ;; `smerge-refined-changed' and makes the old name an obsolete alias.
    ;; Face aliases are not carried here, so the code below names the
    ;; face the alias resolves to.

    (define (%smerge-nonnil v)
      ;; The file's Emacs-nil test: `#f' and `()' are both nil.
      (if (null? v) #f v))

    (define-custom *smerge-refine-ignore-whitespace* #t
      "If non-nil, `smerge-refine' should try to ignore change in whitespace."
      :type 'boolean
      :version "29.1"
      :group 'diff)

    (define smerge-refine-weight-hack #t)
    ;; ^ `(defvar smerge-refine-weight-hack t ...)'.

    (define *smerge--refine-long-words* (make-parameter #f))
    ;; ^ `(defvar smerge--refine-long-words)', which
    ;; `smerge--refine-prepare-regions' `let`-binds.

    (define (smerge--refine-forward n)
      (let ((re "[[:upper:]]?[[:lower:]]+\\|[[:upper:]]+\\|[[:digit:]]+\\|.\\|\n"))
        (parameterize ((*case-fold-search* #f))
          (when (and (*smerge-refine-ignore-whitespace*)
                     ;; smerge-refine-weight-hack causes additional
                     ;; spaces to appear as additional lines as well, so
                     ;; even if diff ignores whitespace changes, it'll
                     ;; report added/removed lines :-(
                     (not smerge-refine-weight-hack))
            (set! re (concat "[ \t]*\\(?:" re "\\)")))
          (let loop ((i 0))
            (when (< i n)
              (if (not (looking-at re)) (error "Smerge refine internal error"))
              (goto-char (match-end 0))
              (loop (+ i 1)))))))

    (define smerge-refine-forward-function smerge--refine-forward)
    ;; ^ `(defvar smerge-refine-forward-function #'smerge--refine-forward)'.
    ;; It is not `let`-bound, so it is a plain variable.

    (define (smerge--refine-chopup-region overlay file . rest)
      "Chopup the region covered by OVERLAY into small elements, one per line.
Save the result into FILE.
If non-nil, PREPROC is called with no argument in a buffer that contains
a copy of the text, just before chopping it up.  It can be used to replace
chars to try and eliminate some spurious differences."
      (let ((preproc (and (pair? rest) (car rest))))
        (with-temp-buffer
          (insert-buffer-substring (overlay-buffer overlay)
                                   (overlay-start overlay)
                                   (overlay-end overlay))
          (when preproc (goto-char (point-min)) (preproc))
          (when (*smerge-refine-ignore-whitespace*)
            ;; It doesn't make much of a difference for
            ;; diff-fine-highlight because we still have the
            ;; _/+/</>/! prefix anyway.  Can still be useful in other
            ;; circumstances.
            (subst-char-in-region (point-min) (point-max) #\newline #\space))
          (goto-char (point-min))
          (while-e (not (eobp))
            (cl-assert (bolp))
            (let ((start (point)))
              (smerge-refine-forward-function 1)
              (let ((len (- (point) start)))
                (cl-assert (>= len 1))
                ;; We add \n after each chunk except after \n, so we get
                ;; one line per text chunk, where each line contains
                ;; just one chunk, except for \n chars which are
                ;; represented by the empty line.
                (if (not (bolp)) (insert #\newline))
                (when (and smerge-refine-weight-hack (> len 1))
                  (let ((s (buffer-substring-no-properties start (point))))
                    ;; The weight-hack inserts N copies of words of size
                    ;; N, so it naturally suffers from an O(N^2) blow up.
                    ;; To circumvent this, we map each long word to a
                    ;; shorter (but still unique) replacement.
                    (when (> len 8)
                      (let ((short (gethash s (*smerge--refine-long-words*))))
                        (if (not short)
                            (begin
                              ;; To avoid accidental conflicts with <=8
                              ;; words, we make sure the replacement is
                              ;; >8 chars.
                              (set! short
                                    (concat (substring s 0 7)
                                            " "
                                            (string
                                             (integer->char
                                              (+ (char->integer #\0)
                                                 (hash-table-count
                                                  (*smerge--refine-long-words*)))))
                                            "\n"))
                              (puthash s short (*smerge--refine-long-words*))))
                        (delete-region start (point))
                        (insert short)
                        (set! s short)))
                    (let loop ((i 1))
                      (when (< i len)
                        (insert s)
                        (loop (+ i 1)))))))))
          (if (not (bolp)) (error "Smerge refine internal error"))
          ;; `utf-8-emacs-unix' has no counterpart here; UTF-8 is what
          ;; this tree writes, and the named departure is recorded.
          (parameterize ((*coding-system-for-write* 'utf-8-unix))
            (write-region (point-min) (point-max) file #f 'nomessage)))))

    (define (smerge--refine-highlight-change ol match-num1 match-num2 props)
      ;; TODO: Add a property pointing to the corresponding text in the
      ;; other region.
      (with-current-buffer (overlay-buffer ol)
        (goto-char (overlay-start ol))
        (let* ((startline (- (string-to-number match-num1) 1))
               (beg (begin
                      ((if smerge-refine-weight-hack
                           forward-char
                           smerge-refine-forward-function)
                       startline)
                      (point)))
               (end (if (eq? #t match-num2)
                        beg
                        (begin
                          ((if smerge-refine-weight-hack
                               forward-char
                               smerge-refine-forward-function)
                           (if match-num2
                               (- (string-to-number match-num2) startline)
                               1))
                          (point)))))
          (cl-assert (<= beg end))
          (when (and (eq? #t match-num2) (not (eolp)))
            ;; FIXME: No idea where this off-by-one comes from, nor why
            ;; it's only within lines.
            (set! beg (+ beg 1))
            (set! end (+ end 1))
            (goto-char end))
          (let ((olbeg beg)
                (olend end))
            (if (> end beg)
                (when (*smerge-refine-ignore-whitespace*)
                  (let ((newend (begin (skip-chars-backward " \t\n" beg)
                                       (point)))
                        (newbeg #f))
                    (set! newbeg (begin (goto-char beg)
                                        (skip-chars-forward " \t\n" newend)
                                        (point)))
                    (if (not (= newend newbeg))
                        (begin
                          ;; The C's backquote is an improper list:
                          ;; `(sym ,A . ,B)', so the property's value
                          ;; is the dotted pair (A . B).
                          (push (cons 'smerge--refine-adjust
                                      (cons (- newbeg beg)
                                            (- end newend)))
                                props)
                          (set! olend newend)
                          (set! olbeg newbeg)))))
                (begin
                  ;; If BEG=END, we have nothing to highlight, but we
                  ;; still want to create an overlay that we can find
                  ;; with char properties, so as to keep track of the
                  ;; position where a text was inserted/deleted, so make
                  ;; it span at a char.
                  (cl-assert (= end beg))
                  (push (cond ((< beg (point-max))
                               (set! olend (+ beg 1))
                               '(smerge--refine-adjust 0 . -1))
                              (else
                               (cl-assert (< (point-min) end))
                               (set! olbeg (- end 1))
                               '(smerge--refine-adjust -1 . 0)))
                        props)))
            (let ((new-ol (make-overlay olbeg olend #f
                                        'front-advance #f)))
              (overlay-put new-ol 'evaporate #t)
              (for-each
               (lambda (x)
                 (if (or (> end beg)
                         (not (memq (car-safe x) '(face font-lock-face))))
                     (overlay-put new-ol (car x) (cdr x))))
               props)
              new-ol)))))

    (define-custom *smerge-refine-shadow-cursor* #t
      "If non-nil, display a shadow cursor on the other side of smerge refined regions.
Its appearance is controlled by the face `smerge-refine-shadow-cursor'."
      :type 'boolean
      :version "31.1")

    (defface 'smerge-refine-shadow-cursor
      '((t :box (:line-width (-1 . -1))))
      "Face placed on a character to highlight it as the shadow cursor.
The presence of the shadow cursor depends on the
variable `smerge-refine-shadow-cursor'.")

    (define (smerge--refine-at-right-margin-p pos window)
      ;; FIXME: `posn-at-point' seems to be costly/slow.
      (let ((posn (posn-at-point pos window)))
        (if posn
            (let ((xy (nth 2 posn)))
              (if (and (pair? xy) (number? (car-safe xy)))
                  (> (+ (car xy)
                        (with-selected-window window
                          (string-pixel-width " ")))
                     (car (window-text-pixel-size window)))
                  #f))
            #f)))

    (define (smerge--refine-shadow-cursor window oldpos dir)
      (let ((ol (window-parameter window 'smerge--refine-shadow-cursor)))
        (if (not (and (*smerge-refine-shadow-cursor*)
                      (memq dir '(entered moved))))
            (if ol (delete-overlay ol))
            (with-current-buffer (window-buffer window)
              (let* ((cursor (window-point window))
                     (other-beg (guard (e (else #f))
                                  (smerge--refine-other-pos cursor))))
                (if (not other-beg)
                    (if ol (delete-overlay ol))
                    (let ((other-end (min (point-max) (+ other-beg 1))))
                      ;; If other-beg/end covers a "wide" char like TAB
                      ;; or LF, the resulting shadow cursor doesn't look
                      ;; like a cursor, so try and convert it to a
                      ;; before-string space.
                      (if (or (and (char=? #\newline (char-after other-beg))
                                   (not (smerge--refine-at-right-margin-p
                                         other-beg window)))
                              (and (char=? #\tab (char-after other-beg))
                                   ;; FIXME: `posn-at-point' seems to be
                                   ;; costly/slow.
                                   (let ((posn (posn-at-point other-beg window)))
                                     (and posn
                                          (let ((xy (nth 2 posn)))
                                            (and (pair? xy)
                                                 (number? (car-safe xy))
                                                 (< (+ 1 (mod (car xy)
                                                              (*tab-width*)))
                                                    (*tab-width*))))))))
                          (set! other-end other-beg))
                      ;; FIXME: Doesn't obey
                      ;; `cursor-in-non-selected-windows'.
                      (if ol
                          (move-overlay ol other-beg other-end)
                          (begin
                            (set! ol (make-overlay other-beg other-end
                                                   #f #t #f))
                            (set-window-parameter
                             window 'smerge--refine-shadow-cursor ol)
                            (overlay-put ol 'window window)
                            (overlay-put ol 'face
                                         'smerge-refine-shadow-cursor)))
                      ;; When the shadow cursor needs to be at EOB (or
                      ;; TAB or EOL), "draw" it as a pseudo space
                      ;; character.
                      (overlay-put ol 'before-string
                                   (if (= other-beg other-end)
                                       (propertize
                                        " " 'face
                                        'smerge-refine-shadow-cursor)
                                       #f)))))))))

    (define (smerge--refine-set-overlay-props ol1 ol2 props-c props-r props-a)
      (let* ((common-props
              (let ((props (list (cons 'evaporate #t)
                                 (cons 'smerge--refine-region #t)
                                 (cons 'cursor-sensor-functions
                                       (list smerge--refine-shadow-cursor)))))
                (for-each
                 (lambda (prop)
                   (when (and (not (memq (car prop) '(face font-lock-face)))
                              (member prop (or (%smerge-nonnil props-r)
                                               props-c))
                              (or (not (and (%smerge-nonnil props-c)
                                            (%smerge-nonnil props-a)
                                            (%smerge-nonnil props-r)))
                                  (member prop props-c)))
                     ;; This PROP is shared among all those overlays.
                     ;; Better keep it also for the
                     ;; `smerge--refine-region' overlays, so the client
                     ;; package recognizes them as being part of the
                     ;; refinement.
                     (push prop props)))
                 (or (%smerge-nonnil props-a) props-c '()))
                props)))
        (when (*smerge-refine-shadow-cursor*)
          (cursor-sensor-mode 1))
        (for-each (lambda (prop)
                    (overlay-put ol1 (car prop) (cdr prop))
                    (overlay-put ol2 (car prop) (cdr prop)))
                  common-props)))

    (define (smerge--refine-prepare-regions ol1 ol2 preproc)
      (let* ((file1 (make-temp-file "diff1"))
             (file2 (make-temp-file "diff2")))
        (parameterize
            ((*smerge--refine-long-words*
              (if smerge-refine-weight-hack
                  (make-hash-table ':size 64 ':test 'equal)
                  #f))
             ;; Don't fsync temp files (Bug#12747).
             (*write-region-inhibit-fsync* #t))
          ;; Chop up regions into smaller elements and save into files.
          (smerge--refine-chopup-region ol1 file1 preproc)
          (smerge--refine-chopup-region ol2 file2 preproc))
        (list file1 file2)))

    (define (smerge-refine-regions beg1 end1 beg2 end2 props-c . rest)
      "Show fine differences in the two regions BEG1..END1 and BEG2..END2.
PROPS-C is an alist of properties to put (via overlays) on the changes.
PROPS-R is an alist of properties to put on removed characters.
PROPS-A is an alist of properties to put on added characters.
If PROPS-R and PROPS-A are nil, put PROPS-C on all changes.
If PROPS-C is nil, but PROPS-R and PROPS-A are non-nil,
put PROPS-A on added characters, PROPS-R on removed characters.
If PROPS-C, PROPS-R and PROPS-A are non-nil, put PROPS-C on changed characters,
PROPS-A on added characters, and PROPS-R on removed characters.

If non-nil, PREPROC is called with no argument in a buffer that contains
a copy of a region, just before preparing it to for `diff'.  It can be
used to replace chars to try and eliminate some spurious differences.
The two regions can be in different buffers (in which case, BEG1 and BEG2
need to be markers to indicate the corresponding buffers)."
      (let ((preproc (and (pair? rest) (car rest)))
            (props-r (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (props-a (and (pair? rest) (pair? (cdr rest))
                          (pair? (cddr rest)) (car (cddr rest)))))
        ;; Cover the two regions with one `smerge--refine-region'
        ;; overlay each.
        (let* ((ol1 (make-overlay beg1 end1
                                  (if (markerp beg1) (marker-buffer beg1) #f)
                                  ;; Make it shrink rather than spread when
                                  ;; editing.
                                  'front-advance #f))
               (ol2 (make-overlay beg2 end2
                                  (if (markerp beg2) (marker-buffer beg2) #f)
                                  'front-advance #f))
               (files (smerge--refine-prepare-regions ol1 ol2 preproc))
               (file1 (car files))
               (file2 (cadr files)))
          (smerge--refine-set-overlay-props ol1 ol2 props-c props-r props-a)
          ;; Call diff on those files.
          (with-temp-buffer
            ;; Allow decoding the EOL format, as on MS-Windows the Diff
            ;; utility might produce CR-LF EOLs.  `utf-8-emacs' has no
            ;; counterpart here; call-process does not consult
            ;; `coding-system-for-read' in this tree (a named
            ;; departure), so only the write side is bound.
            (dynamic-wind
              (lambda () #f)
              (lambda ()
                (call-process (*diff-command*) #f #t #f
                              (if (and (*smerge-refine-ignore-whitespace*)
                                       (not smerge-refine-weight-hack))
                                  ;; Pass -a so diff treats it as a
                                  ;; text file even if it contains \0
                                  ;; and such.  Pass -d so as to get the
                                  ;; smallest change, but also and more
                                  ;; importantly because otherwise it
                                  ;; may happen that diff doesn't behave
                                  ;; like smerge-refine-weight-hack
                                  ;; expects it to.
                                  "-awd" "-ad")
                              file1 file2))
              (lambda ()
                (delete-file file1)
                (delete-file file2)))
            ;; Process diff's output.
            (smerge--refine-apply-diff (current-buffer) ol1 ol2
                                       props-c props-r props-a)))))

    (define-obsolete-function-alias smerge-refine-subst
      smerge-refine-regions "26.1")

    (define (smerge--refine-apply-diff diffbuf ol1 ol2 props-c props-r props-a)
      ;; `smerge--refine-apply-diff-1' isn't careful to preserve the
      ;; position of point, so do it here.
      (let ((pt1 (with-current-buffer (overlay-buffer ol1) (point)))
            (pt2 (with-current-buffer (overlay-buffer ol2) (point))))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (smerge--refine-apply-diff-1 diffbuf ol1 ol2
                                         props-c props-r props-a))
          (lambda ()
            (with-current-buffer (overlay-buffer ol1)
              (goto-char pt1)
              ;; Usually ol1 and ol2 are in the same buffer, so do the
              ;; `set-buffer' from ol1 to maximize the chance that it's
              ;; a no-op.
              (with-current-buffer (overlay-buffer ol2)
                (goto-char pt2)))))))

    (define (smerge--refine-apply-diff-1 diffbuf ol1 ol2
                                         props-c props-r props-a)
      (with-current-buffer diffbuf
        (goto-char (point-min))
        (let ((last1 #f)
              (last2 #f)
              (end1 (overlay-end ol1))
              (end2 (overlay-end ol2)))
          (while-e (not (eobp))
            (if (not (looking-at
                      "\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)?\\([acd]\\)\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)?$"))
                (error "Unexpected patch hunk header: ~a"
                       (buffer-substring (point) (line-end-position))))
            (let ((op (char-after (match-beginning 3)))
                  (m1 (match-string-no-properties 1))
                  (m2 (match-string-no-properties 2))
                  (m4 (match-string-no-properties 4))
                  (m5 (match-string-no-properties 5)))
              (set! last1
                    (smerge--refine-highlight-change
                     ol1 m1 (if (char=? op #\a) #t m2)
                     ;; Try to use props-c only for changed chars,
                     ;; fallback to props-r for changed/removed chars,
                     ;; but if props-r is nil then fallback to props-c.
                     (or (and (char=? op #\c) props-c) props-r props-c)))
              (set! last2
                    (smerge--refine-highlight-change
                     ol2 m4 (if (char=? op #\d) #t m5)
                     ;; Same logic as for removed chars above.
                     (or (and (char=? op #\c) props-c) props-a props-c))))
            (overlay-put last1 'smerge--refine-other last2)
            (overlay-put last2 'smerge--refine-other last1)
            (forward-line 1)              ; Skip hunk header.
            (and (re-search-forward "^[0-9]" #f 'move) ; Skip hunk body.
                 (goto-char (match-beginning 0))))
          (if smerge-refine-weight-hack
              #f
              (begin
                ;; smerge-refine-forward-function when calling in
                ;; chopup may have stopped because it bumped into EOB
                ;; whereas in smerge-refine-weight-hack it may go a bit
                ;; further.
                (if (and last1 (> (overlay-end last1) end1))
                    (move-overlay last1 (overlay-start last1) end1))
                (if (and last2 (> (overlay-end last2) end2))
                    (move-overlay last2 (overlay-start last2) end2)))))))

    (define-command (smerge-refine . rest)
      "Highlight the words of the conflict that are different.
For 3-way conflicts, highlights only two of the three parts.
A numeric argument PART can be used to specify which two parts;
repeating the command will highlight other two parts."
      (interactive
       (if (integer? (*current-prefix-arg*))
           (list (*current-prefix-arg*))
           (begin
             (smerge-match-conflict)
             (let* ((prop (get-text-property (match-beginning 0)
                                             'smerge-refine-part))
                    (part (if (and (consp prop)
                                   (eqv? (buffer-chars-modified-tick)
                                         (car prop)))
                              (cdr prop))))
               ;; If already highlighted, cycle.
               (list (if (integer? part) (+ 1 (mod part 3))))))))
      (let ((part (and (pair? rest) (car rest))))
        (if (and (integer? part) (or (< part 1) (> part 3)))
            (error "No conflict part nb ~a" part))
        (smerge-match-conflict)
        (remove-overlays (match-beginning 0) (match-end 0) 'smerge 'refine)
        ;; Ignore PART if not applicable, and default it if not provided.
        (set! part (cond ((not (match-end 2)) 2)
                         ((= (match-end 1) (match-end 3)) 1)
                         ((integer? part) part)
                         ;; If one of the parts is empty, any refinement
                         ;; using it is trivial and uninteresting.
                         ((= (match-end 1) (match-beginning 1)) 1)
                         ((= (match-end 3) (match-beginning 3)) 3)
                         (else 2)))
        (let* ((n1 (if (= part 1) 2 1))
               (n2 (if (= part 3) 2 3))
               (smerge-use-changed-face
                (and (face-differs-from-default-p 'smerge-refined-changed)
                     (not (face-equal 'smerge-refined-changed
                                      'smerge-refined-added))
                     (not (face-equal 'smerge-refined-changed
                                      'smerge-refined-removed)))))
          (smerge-ensure-match n1)
          (smerge-ensure-match n2)
          (with-silent-modifications
            (put-text-property (match-beginning 0) (+ (match-beginning 0) 1)
                               'smerge-refine-part
                               (cons (buffer-chars-modified-tick) part)))
          (smerge-refine-regions
           (match-beginning n1) (match-end n1)
           (match-beginning n2) (match-end n2)
           (if smerge-use-changed-face
               '((smerge . refine)
                 (font-lock-face . smerge-refined-changed))
               #f)
           #f
           (if (not smerge-use-changed-face)
               '((smerge . refine)
                 (font-lock-face . smerge-refined-removed))
               #f)
           (if (not smerge-use-changed-face)
               '((smerge . refine)
                 (font-lock-face . smerge-refined-added))
               #f)))))

    (define (smerge--refine-other-pos pos)
      (let* ((covering-ol
              (let ((ols (overlays-at pos)))
                (while-e (and (pair? ols)
                              (not (overlay-get (car ols)
                                                'smerge--refine-region)))
                  (set! ols (cdr ols)))
                (or (car ols)
                    (user-error "Not inside a refined region"))))
             (ref-pos
              (if (or (get-char-property pos 'smerge--refine-other)
                      (get-char-property (- pos 1) 'smerge--refine-other))
                  pos
                  (let ((next (next-single-char-property-change
                               pos 'smerge--refine-other #f
                               (overlay-end covering-ol)))
                        (prev (previous-single-char-property-change
                               pos 'smerge--refine-other #f
                               (overlay-start covering-ol))))
                    (cond
                     ((and (> prev (overlay-start covering-ol))
                           (or (>= next (overlay-end covering-ol))
                               (> (- next pos) (- pos prev))))
                      prev)
                     ((< next (overlay-end covering-ol)) next)
                     (else (user-error
                            "No \"other\" position info found"))))))
             (boundary
              (cond
               ((< ref-pos pos)
                (let ((adjust (get-char-property (- ref-pos 1)
                                                 'smerge--refine-adjust)))
                  (min pos (+ ref-pos (or (cdr adjust) 0)))))
               ((> ref-pos pos)
                (let ((adjust (get-char-property ref-pos
                                                 'smerge--refine-adjust)))
                  (max pos (- ref-pos (or (car adjust) 0)))))
               (else ref-pos)))
             (other-forw (get-char-property ref-pos 'smerge--refine-other))
             (other-back (get-char-property (- ref-pos 1)
                                            'smerge--refine-other))
             (other (or other-forw other-back))
             (dist (- boundary pos)))
        (if (not (overlay-start other))
            (user-error "The \"other\" position has vanished")
            (- (if other-forw
                   (- (overlay-start other)
                      (or (car (overlay-get other 'smerge--refine-adjust)) 0))
                   (+ (overlay-end other)
                      (or (cdr (overlay-get other 'smerge--refine-adjust)) 0)))
               dist))))

    (define-command (smerge-refine-exchange-point)
      "Go to the matching position in the other chunk."
      (interactive '())
      (goto-char (smerge--refine-other-pos (point))))

    (define-command (smerge-swap)
      "Swap the \"Upper\" and the \"Lower\" chunks.
Can be used before things like `smerge-keep-all' or `smerge-resolve' where the
ordering can have some subtle influence on the result, such as preferring the
spacing of the \"Lower\" chunk."
      (interactive '())
      (smerge-match-conflict)
      (goto-char (match-beginning 3))
      (let ((txt3 (delete-and-extract-region (point) (match-end 3))))
        (insert (delete-and-extract-region (match-beginning 1)
                                           (match-end 1)))
        (goto-char (match-beginning 1))
        (insert txt3)))

    (define-command (smerge-extend otherpos)
      "Extend current conflict with some of the surrounding text.
Point should be inside a conflict and OTHERPOS should be either a marker
indicating the position until which to extend the conflict (either before
or after the current conflict),
OTHERPOS can also be an integer indicating the number of lines over which
to extend the conflict.  If positive, it extends over the lines following
the conflict and other, it extends over the lines preceding the conflict.
When used interactively, you can specify OTHERPOS either using an active
region, or with a numeric prefix.  By default it uses a numeric prefix of 1."
      (interactive
       (list (if (use-region-p) (mark-marker)
                 (prefix-numeric-value (*current-prefix-arg*)))))
      ;; FIXME: If OTHERPOS is inside (or next to) another conflict
      ;; or if there are conflicts between the current conflict and
      ;; OTHERPOS, we end up messing up the conflict markers.  We should
      ;; merge the conflicts instead!
      (guard (e (else (if (not (markerp otherpos))
                          (raise e)
                          (begin
                            (goto-char (let ((p otherpos))
                                         (set! otherpos (point-marker))
                                         p))
                            (smerge-match-conflict)))))
        (smerge-match-conflict))
      (let ((beg (match-beginning 0))
            (end (copy-marker (match-end 0)))
            (text #f))
        (when (integer? otherpos)
          (goto-char (if (>= otherpos 0) end beg))
          (set! otherpos
                (copy-marker (line-beginning-position (+ otherpos 1)))))
        (set! text (cond
                    ((<= (marker-position end)
                         (if (markerp otherpos)
                             (marker-position otherpos)
                             otherpos))
                     (buffer-substring end otherpos))
                    ((<= (if (markerp otherpos)
                             (marker-position otherpos)
                             otherpos)
                         beg)
                     (buffer-substring otherpos beg))
                    (else (user-error
                           "The other end should be outside the conflict"))))
        (let ((forw? (<= (marker-position end)
                         (if (markerp otherpos)
                             (marker-position otherpos)
                             otherpos))))
          (let loop ((i 0))
            (when (< i 3)
              (let* ((mn (- 3 i))
                     (me ((if forw? match-end match-beginning) mn)))
                (when me
                  (goto-char me)
                  (insert text)))
              (loop (+ i 1))))
          (delete-region (if forw? end beg) otherpos))))

    
    ;;----------------------------------------------------------------
    ;; Intelligent resolution (`smerge-mode.el:421'-`:661')
    ;;----------------------------------------------------------------
    ;;
    ;; A placement departure: Emacs has this cluster before the keep
    ;; commands; the tranche order put the keep/diff commands in first.
    ;;
    ;; `smerge-batch-resolve' is **not carried**: it walks
    ;; `command-line-args-left', which this tree's launcher does not
    ;; expose (it parses with SRFI 37 and keeps no remainder).

    (define smerge-resolve--normalize-re "[\n\t][ \t\n]*\\| [ \t\n]+")
    ;; ^ `(defconst smerge-resolve--normalize-re ...)'.

    (define (smerge--default-resolve-function)
      ;; Emacs's default `(lambda () (user-error ...))': it takes *no*
      ;; argument, so the one-argument call `smerge-resolve' makes for
      ;; SAFE is a wrong-number-of-arguments error, caught by the same
      ;; `ignore-errors' that catches the user-error.
      (user-error "Don't know how to resolve"))

    (define *smerge-resolve-function*
      (make-parameter smerge--default-resolve-function))
    ;; ^ `(defvar smerge-resolve-function (lambda () (user-error ...)))':
    ;; modes `setq-local' it, so it is a buffer-local accessor pair over
    ;; this global default.

    (define (smerge-resolve-function)
      (let ((v (buffer-local-value (current-buffer)
                                   'smerge-resolve-function
                                   (*smerge-resolve-function*))))
        (if v v (*smerge-resolve-function*))))
    (define (set!smerge-resolve-function value)
      (set-buffer-local-value! (current-buffer)
                               'smerge-resolve-function value)
      value)

    (define (smerge-apply-resolution-patch buf m0b m0e m3b m3e . rest)
      "Replace the conflict with a bunch of subconflicts.
BUF contains a plain diff between match-1 and match-3."
      (let* ((m2b (and (pair? rest) (car rest)))
             (line 1)
            (textbuf (current-buffer))
            (name1 (begin (goto-char m0b)
                          (buffer-substring (+ (point) 8)
                                            (line-end-position))))
            (name2 (if m2b
                       (begin (goto-char m2b)
                              (forward-line -1)
                              (buffer-substring (+ (point) 8)
                                                (line-end-position)))
                       #f))
            (name3 (begin (goto-char m0e)
                          (forward-line -1)
                          (buffer-substring (+ (point) 8)
                                            (line-end-position)))))
        (smerge-remove-props m0b m0e)
        (delete-region m3e m0e)
        (delete-region m0b m3b)
        (set! m3b m0b)
        (set! m3e (- m3e (- m3b m0b)))
        (goto-char m3b)
        (with-current-buffer buf
          (goto-char (point-min))
          (while-e (not (eobp))
            (if (not (looking-at
                      "\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)?\\([acd]\\)\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)?$"))
                (error "Unexpected patch hunk header: ~a"
                       (buffer-substring (point) (line-end-position)))
                (let* ((op (char-after (match-beginning 3)))
                       (startline (+ (string-to-number (match-string 1))
                                     ;; No clue why this is the way it
                                     ;; is, but line numbers seem to be
                                     ;; off-by-one for `a' ops.
                                     (if (char=? op #\a) 1 0)))
                       (endline (if (char=? op #\a)
                                    startline
                                    (+ 1 (if (match-end 2)
                                             (string-to-number
                                              (match-string 2))
                                             startline))))
                       (lines (- endline startline))
                       (otherlines (cond
                                    ((char=? op #\d) #f)
                                    ((not (match-end 5)) 1)
                                    (else (- (string-to-number
                                              (match-string 5))
                                             (string-to-number
                                              (match-string 4))
                                             -1))))
                       (othertext #f))
                  (forward-line 1)                  ; Skip header.
                  (forward-line lines)              ; Skip deleted text.
                  (if (char=? op #\c) (forward-line 1)) ; Skip separator.
                  (set! othertext
                        (if (not otherlines)
                            ""
                            (let ((pos (point)))
                              (let loop ((i 0))
                                (when (< i otherlines)
                                  (delete-char 2)
                                  (forward-line 1)
                                  (loop (+ i 1))))
                              (buffer-substring pos (point)))))
                  (with-current-buffer textbuf
                    (forward-line (- startline line))
                    (insert "<<<<<<< " name1 "\n" othertext
                            (if name2 (concat "||||||| " name2 "\n") "")
                            "=======\n")
                    (forward-line lines)
                    (insert ">>>>>>> " name3 "\n")
                    (set! line endline))))))))

    (define (smerge-resolve--extract-comment beg end)
      "Extract the text within the comments that span BEG..END."
      (save-excursion
        (let ((comments '())
              (combeg #f))
          (goto-char beg)
          (let loop ()
            (when (< (point) end)
              (set! combeg (comment-search-forward end #t))
              (when combeg
                (let ((beg (point)))
                  (goto-char combeg)
                  (comment-forward 1)
                  (save-excursion
                    (comment-enter-backward)
                    (push " " comments)
                    (push (buffer-substring-no-properties beg (point))
                          comments)))
                (loop))))
          (push " " comments)
          (with-temp-buffer
            (apply insert (nreverse comments))
            (goto-char (point-min))
            (while-e (re-search-forward smerge-resolve--normalize-re #f #t)
              (replace-match " "))
            (buffer-string)))))

    (define (smerge-resolve--normalize beg end)
      (replace-regexp-in-string
       smerge-resolve--normalize-re " "
       (concat " " (buffer-substring-no-properties beg end) " ")))

    (define (%smerge-call-resolve-function . args)
      ;; Emacs `funcall's the variable, which modes hold as a *symbol*;
      ;; a symbol naming a command resolves through the command table.
      (let ((f (smerge-resolve-function)))
        (cond ((procedure? f) (apply f args))
              ((symbol? f)
               (let ((record (command-record-named (symbol->string f))))
                 (if record
                     (apply (command-procedure record) args)
                     (error "Void function: ~a" f))))
              (else (error "Invalid function: ~a" f)))))

    (define-command (smerge-resolve . rest)
      "Resolve the conflict at point intelligently.
This relies on mode-specific knowledge and thus only works in some
major modes.  Uses `smerge-resolve-function' to do the actual work."
      (interactive '())
      (let ((safe (and (pair? rest) (car rest)))
            (m #f) (b #f) (o #f)
            (choice #f))
        (smerge-match-conflict)
        ;; FIXME: This ends up removing the refinement-highlighting when
        ;; no resolution is performed.
        (smerge-remove-props (match-beginning 0) (match-end 0))
        (let ((md (match-data))
              (m0b (match-beginning 0))
              (m1b (match-beginning 1))
              (m2b (match-beginning 2))
              (m3b (match-beginning 3))
              (m0e (match-end 0))
              (m1e (match-end 1))
              (m2e (match-end 2))
              (m3e (match-end 3))
              (buf (generate-new-buffer " *smerge*")))
          (dynamic-wind
            (lambda () #f)
            (lambda ()
              (cond
               ;; Trivial diff3 -A non-conflicts.
               ((and (= (match-end 1) (match-end 3))
                     (= (match-beginning 1) (match-beginning 3)))
                (smerge-keep-n 3))
               ;; Mode-specific conflict resolution.
               ((ignore-errors
                  (atomic-change-group
                    (if safe
                        (%smerge-call-resolve-function safe)
                        (%smerge-call-resolve-function))
                    #t))
                ;; Nothing to do: the resolution function has done it
                ;; already.
                #f)
               ;; Non-conflict.
               ((and (= m1e m3e) (= m1b m3b))
                (set-match-data md) (smerge-keep-n 3))
               ;; Refine a 2-way conflict using "diff -b".
               ;; In case of a 3-way conflict with an empty base
               ;; (i.e. 2 conflicting additions), we do the same,
               ;; presuming that the 2 additions should be somehow
               ;; merged rather than concatenated.
               ((let ((lines (count-lines m3b m3e)))
                  (set! m (make-temp-file "smm"))
                  (write-region m1b m1e m #f 'silent)
                  (set! o (make-temp-file "smo"))
                  (write-region m3b m3e o #f 'silent)
                  (not (or (= m1b m1e) (= m3b m3e)
                           (and (not (= 0 (call-process (*diff-command*)
                                                        #f buf #f "-b" o m)))
                                ;; TODO: We don't know how to do the
                                ;; refinement if there's a non-empty
                                ;; ancestor and m1 and m3 aren't just
                                ;; plain equal.
                                m2b (not (= m2b m2e)))
                           (with-current-buffer buf
                             (goto-char (point-min))
                             ;; Make sure there's some refinement.
                             (looking-at
                              (concat "1," (number-to-string lines)
                                      "c"))))))
                (smerge-apply-resolution-patch buf m0b m0e m3b m3e m2b))
               ;; "Mere whitespace changes" conflicts.
               ((and m2e
                     (begin
                       (set! b (make-temp-file "smb"))
                       (write-region m2b m2e b #f 'silent)
                       (with-current-buffer buf (erase-buffer))
                       ;; Only minor whitespace changes made locally.
                       ;; BEWARE: pass "-c" 'cause the output is reused
                       ;; in the next test.
                       (= 0 (call-process (*diff-command*) #f buf #f
                                          "-bc" b m))))
                (set-match-data md)
                (smerge-keep-n 3))
               ;; Try "diff -b BASE UPPER | patch LOWER".
               ((and (not safe) m2e b
                     ;; If the BASE is empty, this would just
                     ;; concatenate the two, which is rarely right.
                     (not (= m2b m2e))
                     ;; BEWARE: we're using here the patch of the
                     ;; previous test.
                     (begin
                       (with-current-buffer buf
                         (= 0 (call-process-region
                               (point-min) (point-max) "patch" #t #f #f
                               "-r" null-device "--no-backup-if-mismatch"
                               "-fl" o)))))
                (save-restriction
                  (narrow-to-region m0b m0e)
                  (smerge-remove-props m0b m0e)
                  (insert-file-contents o #f #f #f #t)))
               ;; Try "diff -b BASE LOWER | patch UPPER".
               ((and (not safe) m2e b
                     ;; If the BASE is empty, this would just
                     ;; concatenate the two, which is rarely right.
                     (not (= m2b m2e))
                     (begin
                       (write-region m3b m3e o #f 'silent)
                       (call-process (*diff-command*) #f buf #f "-bc" b o)
                       (with-current-buffer buf
                         (= 0 (call-process-region
                               (point-min) (point-max) "patch" #t #f #f
                               "-r" null-device "--no-backup-if-mismatch"
                               "-fl" m)))))
                (save-restriction
                  (narrow-to-region m0b m0e)
                  (smerge-remove-props m0b m0e)
                  (insert-file-contents m #f #f #f #t)))
               ;; If the conflict is only made of comments, and one of
               ;; the two changes is only rearranging spaces (e.g.
               ;; reflowing text) while the other is a real change, drop
               ;; the space-rearrangement.
               ((and m2e
                     (comment-only-p m1b m1e)
                     (comment-only-p m2b m2e)
                     (comment-only-p m3b m3e)
                     (let ((t1 (smerge-resolve--extract-comment m1b m1e))
                           (t2 (smerge-resolve--extract-comment m2b m2e))
                           (t3 (smerge-resolve--extract-comment m3b m3e)))
                       (cond
                        ((and (equal? t1 t2) (not (equal? t2 t3)))
                         (set! choice 3))
                        ((and (not (equal? t1 t2)) (equal? t2 t3))
                         (set! choice 1)))))
                (set-match-data md)
                (smerge-keep-n choice))
               ;; Idem, when the conflict is contained within a single
               ;; comment.
               ((save-excursion
                  (and m2e
                       (nth 4 (syntax-ppss m0b))
                       ;; If there's a conflict earlier in the file,
                       ;; syntax-ppss is not reliable.
                       (not (re-search-backward smerge-begin-re #f #t))
                       (begin (goto-char (nth 8 (syntax-ppss m0b)))
                              (forward-comment 1)
                              (> (point) m0e))
                       (let ((t1 (smerge-resolve--normalize m1b m1e))
                             (t2 (smerge-resolve--normalize m2b m2e))
                             (t3 (smerge-resolve--normalize m3b m3e)))
                         (cond
                          ((and (equal? t1 t2) (not (equal? t2 t3)))
                           (set! choice 3))
                          ((and (not (equal? t1 t2)) (equal? t2 t3))
                           (set! choice 1))))))
                (set-match-data md)
                (smerge-keep-n choice))
               (else
                (user-error "Don't know how to resolve"))))
            (lambda ()
              (if (buffer-name buf) (kill-buffer buf))
              (if m (delete-file m))
              (if b (delete-file b))
              (if o (delete-file o))))
          (smerge-auto-leave))))

    (define-command (smerge-resolve-all)
      "Perform automatic resolution on all conflicts."
      (interactive '())
      (save-excursion
        (goto-char (point-min))
        (while-e (re-search-forward smerge-begin-re #f #t)
          (guard (e (else (message "~a" e)))
            (smerge-match-conflict)
            (smerge-resolve 'safe)))))

    (define smerge-text-properties
      ;; ^ `(defvar smerge-text-properties '(help-echo ... keymap ...))'.
      ;; The keymap is built with the tree's keymap object rather than
      ;; read as `(keymap (down-mouse-3 . ...))'; the command it names is
      ;; resolved by the dispatcher when the key is pressed.
      (list 'help-echo "merge conflict: mouse-3 shows a menu"
            'keymap (let ((m (make-sparse-keymap)))
                      (define-key m (kbd "<down-mouse-3>")
                                  'smerge-popup-context-menu)
                      m)))
    ;; ^ mouse-face highlight is the overlay's `mouse-face', set where
    ;; the conflict overlay is made.

    (easy-menu-define smerge-context-menu #f
      "Context menu for upper area in `smerge-mode'."
      '(nil
        #("Keep Current" smerge-keep-current
          :help "Use current (at point) version")
        #("Kill Current" smerge-kill-current
          :help "Remove current (at point) version")
        #("Keep All" smerge-keep-all :help "Keep all three versions")
        "---"
        #("More..." (popup-menu smerge-mode-menu)
          :help "Show full SMerge mode menu")))

    (define-command (smerge-popup-context-menu event)
      "Pop up the Smerge mode context menu under mouse."
      (interactive "e")
      (if (and (smerge-mode-variable)
               (save-excursion
                 (posn-set-point (event-end event))
                 (smerge-check 1)))
          (begin
            (posn-set-point (event-end event))
            (smerge-match-conflict)
            (let ((i (smerge-get-current))
                  (o #f))
              (if (<= i 0)
                  ;; Out of range.
                  (popup-menu smerge-mode-menu)
                  ;; Install overlay.
                  (begin
                    (set! o (make-overlay (match-beginning i)
                                          (match-end i)))
                    (dynamic-wind
                      (lambda () #f)
                      (lambda ()
                        (overlay-put o 'face 'highlight)
                        (sit-for 0)     ; Display the new highlighting.
                        (popup-menu smerge-context-menu))
                      ;; Delete overlay.
                      (lambda () (delete-overlay o)))))))
          ;; There's no conflict at point, the text-props are just
          ;; obsolete.
          (save-excursion
            (let ((beg (re-search-backward smerge-end-re #f #t))
                  (end (re-search-forward smerge-begin-re #f #t)))
              (smerge-remove-props (or beg (point-min))
                                   (or end (point-max)))
              ;; `(push event unread-command-events)'.
              (*unread-command-events*
               (cons event (*unread-command-events*)))))))

    (define-command (smerge-makeup-conflict pt1 pt2 pt3 . rest)
      "Insert diff3 markers to make a new conflict.
Uses point and mark for two of the relevant positions and previous marks
for the other ones.
By default, makes up a 2-way conflict,
with a \\[universal-argument] prefix, makes up a 3-way conflict."
      (interactive
       (list (point)
             (mark)
             (begin (pop-mark) (mark))
             (if (*current-prefix-arg*)
                 (begin (pop-mark) (mark))
                 #f)))
      (let* ((pt4 (and (pair? rest) (car rest)))
             (pts (sort (append (list pt1 pt2 pt3)
                                (if pt4 (list pt4) '()))
                        >=))
             (pt1 (list-ref pts 0))
             (pt2 (list-ref pts 1))
             (pt3 (list-ref pts 2))
             (pt4 (and pt4 (list-ref pts 3))))
        ;; Start from the end so as to avoid problems with pos-changes.
        (goto-char pt1) (beginning-of-line)
        (insert ">>>>>>> LOWER\n")
        (goto-char pt2) (beginning-of-line)
        (insert "=======\n")
        (goto-char pt3) (beginning-of-line)
        (when pt4
          (insert "||||||| BASE\n")
          (goto-char pt4) (beginning-of-line))
        (insert "<<<<<<< UPPER\n"))
      (if (smerge-mode-variable) #f (smerge-mode 1))
      (smerge-refine))

    (define-custom *smerge-change-buffer-confirm* #t
      "If non-nil, request confirmation before moving to another buffer."
      :type 'boolean)

    (define *vc-find-conflicted-file-function*
      ;; `vc.el's, which is not ported; the seam says so by name.
      (make-parameter
       (lambda () (user-error "VC is not ported"))))

    (define-command (smerge-vc-next-conflict)
      "Go to next conflict, possibly in another file.
First tries to go to the next conflict in the current buffer, and if not
found, uses VC to try and find the next file with conflict."
      (interactive '())
      (guard (e (else
                 (if (and (or (*smerge-change-buffer-confirm*)
                              (and (buffer-modified-p (current-buffer))
                                   buffer-file-name))
                          (not (or (eq? (*last-command*) (*this-command*))
                                   ;; Called via M-x!?
                                   (eqv? 13 (*last-command-event*)))))
                     ;; FIXME: Don't emit this message if
                     ;; `vc-find-conflicted-file' won't go to another
                     ;; file anyway.
                     (begin
                       (message (if (buffer-modified-p (current-buffer))
                                    "No more conflicts here.  Repeat to save and go to next buffer"
                                    "No more conflicts here.  Repeat to go to next buffer"))
                       (if (and (buffer-modified-p (current-buffer))
                                buffer-file-name)
                           (save-buffer))
                       ((*vc-find-conflicted-file-function*))
                       ;; At this point, the caret will only be at a
                       ;; conflict marker if the file did not correspond
                       ;; to an opened buffer.  Otherwise we need to jump
                       ;; to a marker explicitly.
                       (if (not (looking-at "^<<<<<<<"))
                           (let ((prev-pos (point)))
                             (goto-char (point-min))
                             (if (not (ignore-errors (not (smerge-next))))
                                 (goto-char prev-pos))))))))
        (smerge-next)))

    ))
