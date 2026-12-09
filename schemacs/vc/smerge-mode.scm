(define-library (schemacs vc smerge-mode)
  ;; GNU Emacs's `lisp/vc/smerge-mode.el' (Emacs 31.1) - **tranche 1**:
  ;; the conflict model (`smerge-match-conflict`, `smerge-find-conflict`,
  ;; `smerge-check`), the keep/kill/diff commands, the combine pair,
  ;; `smerge-ediff`, the minor mode and `smerge-start-session`.
  ;;
  ;; **Not yet in this file**, with what each waits on, in Emacs's
  ;; order: the resolve cluster (`smerge-resolve` and its helpers,
  ;; `smerge-resolve-all`, `smerge-batch-resolve`) - it leans on
  ;; `diff-mode`'s refinement and `vc`; the refine cluster
  ;; (`smerge-refine-regions`, `smerge--refine-*`, `smerge-refine`,
  ;; `smerge-refine-exchange-point`, `smerge-extend`); `smerge-swap`,
  ;; `smerge-makeup-conflict`, `smerge-popup-context-menu` (the refine
  ;; overlay menu), `smerge-vc-next-conflict` (vc) and
  ;; `smerge-batch-resolve`.
  ;;
  ;; **Departures.**
  ;;
  ;;   * The three `define-obsolete-face-alias` forms are not carried
  ;;     (`smerge-mine`, `smerge-other`, `smerge-refined-change`): the
  ;;     macro is faces.el's and this tree has no face aliases; only the
  ;;     new names are used.
  ;;   * `smerge-auto-leave`'s `(push (list 'apply 'smerge-mode 1)
  ;;     buffer-undo-list)` is not carried - this tree has no undo-list
  ;;     variable to push onto; the mode is still turned off.
  ;;   * `smerge-text-properties` omits its `keymap` entry (the popup
  ;;     context menu, refine tranche); the help-echo is kept.
  ;;   * `smerge-mode-menu` carries the items whose commands this file
  ;;     defines, in Emacs's order; Resolve and Refine come with their
  ;;     tranches, and a few deferred commands' separators are dropped.
  ;;   * `diff-refine` (diff-mode's defcustom) is declared here so the
  ;;     mode and the navigation read a real option - a placement
  ;;     departure until `diff-mode.scm` lands.
  ;;   * The navigation's BODY (the optional `smerge-refine` after
  ;;     `smerge-next`) is not passed: it is the refine tranche's.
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
          move-overlay make-overlay delete-overlay *inhibit-read-only*
          major-mode buffer-modified-tick save-current-buffer set-buffer)
    (only (schemacs editfns) point point-min point-max goto-char insert message
          buffer-substring buffer-substring-no-properties delete-region
          line-beginning-position forward-line save-excursion
          insert-buffer-substring)
    (only (schemacs search) looking-at re-search-forward re-search-backward
          string-match regexp-quote replace-match
          match-beginning match-end match-data set-match-data
          match-string-no-properties)
    (only (schemacs files) write-region make-temp-file file-relative-name
          delete-file kill-buffer)
    (only (schemacs fileio) expand-file-name file-name-nondirectory)
    (only (schemacs fns) mapcar concat nth)
    (only (schemacs data) aref /=)
    (only (schemacs textprop) remove-text-properties)
    (only (schemacs marker) move-marker copy-marker)
    (only (schemacs subr) with-silent-modifications user-error add-hook)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs simple) buffer-disable-undo buffer-enable-undo)
    (only (schemacs cmds) beginning-of-line)
    (only (schemacs vc diff) *diff-command* *diff-switches*
          diff-check-labels *diff-mode-function*)
    (only (schemacs window) current-window-configuration
          set-window-configuration display-buffer)
    (only (schemacs command) define-command)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs faces) defface)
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
          smerge-ediff-buf set!smerge-ediff-buf)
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
      '((default :inherit smerge-refined-change)
        (((class color) (min-colors 88) (background light))
         :background "#ffbbbb")
        (((class color) (min-colors 88) (background dark))
         :background "#882222")
        (t :inverse-video #t))
      "Face used for removed characters shown by `smerge-refine'."
      ':version "24.3")

    (defface 'smerge-refined-added
      '((default :inherit smerge-refined-change)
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
        #("Combine" smerge-combine-with-next
          :help "Combine current conflict with next"
          :active (smerge-check 1))))

    (define smerge-font-lock-keywords
      (list (list 'smerge-find-conflict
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
    (easy-mmode-define-navigation smerge smerge-begin-re "conflict")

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
    ))
