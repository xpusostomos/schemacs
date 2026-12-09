(define-library (schemacs vc ediff-merg)
  ;; GNU Emacs's `lisp/vc/ediff-merg.el' (Emacs 31.1), ported whole.
  ;;
  ;; **Departures a reader must know.**
  ;;
  ;;   * `ediff-default-variant' is a `defcustom' here as in Emacs, and
  ;;     read by calling it `(ediff-default-variant)'. `ediff-diff.el'
  ;;     is *below* this library and reads the option in six places
  ;;     (ediff-diff.el:408, :478, :995, :1015), so that library has a
  ;;     seam, `*ediff-default-variant-function*', whose default answers
  ;;     `combined'; this library installs the reader at load. The
  ;;     internal thunk that seam stood in for in ediff-diff is no
  ;;     longer exported from there: this library owns the Emacs name.
  ;;   * `ediff-quit-merge-hook''s standard is
  ;;     `ediff-maybe-save-and-delete-merge', which is ediff-util's
  ;;     (ediff-util.el:2627) and above this library, so the hook is
  ;;     declared empty here and ediff-util installs that function as
  ;;     its default when it loads (`define-custom' evaluates STANDARD
  ;;     at the declaration, and a hook here holds the *procedure* where
  ;;     Emacs holds a symbol).
  ;;   * Four ediff-util functions are called across the layer - Emacs
  ;;     requires ediff-merg *from* ediff-util, so this library is the
  ;;     lower one: `ediff-get-region-contents',
  ;;     `ediff-copy-diff', `ediff-jump-to-difference' and
  ;;     `ediff-recenter' arrive through `*ediff-...-function*' seam
  ;;     parameters, installed by ediff-util as it loads.
  ;;     `ediff-get-diff-posn' comes from ediff-diff, which declares its
  ;;     seam beside the `ediff-diff.el' code that uses it.
  ;;   * `ediff-show-clashes-only' and
  ;;     `ediff-skip-merge-regions-that-differ-from-default' are
  ;;     `:local t' options in Emacs, i.e. buffer-local in the control
  ;;     buffer. This port keeps the options global with the other Ediff
  ;;     options (ediff-wind.scm's header names the same departure for
  ;;     its own); nothing outside the control buffer reads them.
  ;;   * `state-of-merge' is a `defvar' in Emacs only because two
  ;;     functions `setq' it; it is never read outside this file, and
  ;;     `ediff-do-merge' binds it locally anyway. It is a local
  ;;     variable here, and the `(defvar state-of-merge)' line has no
  ;;     counterpart.
  ;;   * `ediff-set-state-of-all-diffs-in-all-buffers' is a
  ;;     `defsubst' in Emacs; a procedure here.
  ;;   * **Order**: `ediff-merge-changed-from-default-p'
  ;;     (ediff-merg.el:341) and `ediff-combine-diffs' (`:301') are
  ;;     defined before their callers here, not at their Emacs
  ;;     positions (`:104', `:184' call them): a compiled Scheme
  ;;     library resolves names in order, and Emacs's late binding has
  ;;     no counterpart. Every other definition keeps the file's order.
  ;;   * `ediff-set-merge-mode' removes itself from
  ;;     `write-file-functions' for effect only; the return value
  ;;     (`remove-hook''s nil) is what keeps a save from being treated
  ;;     as already done (measured in Emacs: `normal-mode' answers nil,
  ;;     so the function's body never short-circuits a save).
  (import
    (scheme base)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs custom) define-custom)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs editfns) message format format-message goto-char)
    (only (schemacs search) string-match regexp-quote search-forward
          match-beginning match-end)
    (only (schemacs fns) nth concat delete symbol-name)
    (only (schemacs data) mod)
    (only (schemacs subr) user-error remove-hook intern)
    (only (schemacs files) normal-mode *write-file-functions*)
    (only (schemacs frame) window-height)
    (only (schemacs minibuffer) completing-read)
    (only (schemacs vc ediff-init)
          ediff-buffer-C ediff-control-buffer
          ediff-current-difference ediff-number-of-differences
          ediff-merge-job ediff-merge-job-value ediff-with-current-buffer
          ediff-get-state-of-diff ediff-set-state-of-diff
          ediff-get-state-of-merge ediff-set-state-of-merge)
    (only (schemacs vc ediff-diff)
          *ediff-get-diff-posn-function*
          *ediff-default-variant-function*
          *ediff-looks-like-combined-merge-function*)
    (only (schemacs vc ediff-wind)
          ediff-window-A ediff-window-C ediff-merge-window-share
          set!ediff-merge-window-share
          ediff-window-config-saved set!ediff-window-config-saved))
  (export
   ediff-quit-merge-hook ediff-default-variant ediff-combination-pattern
   ediff-show-clashes-only ediff-skip-merge-regions-that-differ-from-default
   *ediff-get-region-contents-function* *ediff-copy-diff-function*
   *ediff-jump-to-difference-function* *ediff-recenter-function*
   ediff-merge-region-is-non-clash ediff-merge-region-is-non-clash-to-skip
   ediff-skip-merge-region-if-changed-from-default-p
   ediff-get-combined-region ediff-set-state-of-all-diffs-in-all-buffers
   ediff-set-state-of-diff-in-all-buffers ediff-set-merge-mode
   ediff-do-merge ediff-re-merge ediff-shrink-window-C ediff-combine-diffs
   ediff-looks-like-combined-merge ediff-merge-changed-from-default-p)
  (begin

    (define (ediff--not-ported name)
      ;; The library's stand-in for a function a library above this one
      ;; owns; the real one replaces it when that library loads.
      (lambda args
        (error (string-append (symbol->string name)
                              " is not available: (schemacs vc ediff-util)"
                              " is not loaded"))))

    (define *ediff-get-region-contents-function*
      ;; ediff-util's `ediff-get-region-contents' (ediff-util.el:3576),
      ;; "(N BUF-TYPE CTRL-BUF &optional START END)".
      (make-parameter (ediff--not-ported 'ediff-get-region-contents)))
    (define *ediff-copy-diff-function*
      ;; ediff-util's `ediff-copy-diff' (ediff-util.el:1954),
      ;; "(N FROM-BUF-TYPE TO-BUF-TYPE &optional BATCH-INVOCATION
      ;; REG-TO-COPY)".
      (make-parameter (ediff--not-ported 'ediff-copy-diff)))
    (define *ediff-jump-to-difference-function*
      ;; ediff-util's `ediff-jump-to-difference' (ediff-util.el:1773).
      (make-parameter (ediff--not-ported 'ediff-jump-to-difference)))
    (define *ediff-recenter-function*
      ;; ediff-util's `ediff-recenter' (ediff-util.el:721).
      (make-parameter (ediff--not-ported 'ediff-recenter)))

    ;; Options (`:38-90')
    (define-custom ediff-quit-merge-hook '()
      "Hooks to run before quitting a merge job.
The most common use is to save and delete the merge buffer."
      ;; Emacs's standard is `ediff-maybe-save-and-delete-merge', which
      ;; ediff-util defines above this library; it installs it.

      :type 'hook :group 'ediff-merge)

    (define-custom ediff-default-variant 'combined
      "The variant to be used as a default for buffer C in merging.
Valid values are the symbols `default-A', `default-B', and `combined'."
      :type '(radio (const default-A) (const default-B) (const combined))
      :group 'ediff-merge)

    (define-custom ediff-combination-pattern
      (list "<<<<<<< variant A" 'A ">>>>>>> variant B" 'B
            "####### Ancestor" 'Ancestor "======= end")
      "Pattern to be used for combining difference regions in buffers A and B.
The value must be a list of the form
\(STRING1 bufspec1  STRING2 bufspec2 STRING3 bufspec3 STRING4)
where bufspec is the symbol A, B, or Ancestor.  For instance, if the value is
`(STRING1 A  STRING2 Ancestor STRING3 B STRING4)' then the
combined text will look like this:

STRING1
diff region from variant A
STRING2
diff region from the ancestor
STRING3
diff region from variant B
STRING4"
      :type '(choice (list string symbol string symbol string)
                     (list string symbol string symbol string symbol string))
      :group 'ediff-merge)

    (define-custom ediff-show-clashes-only #f
      "If t, show only diff regions where both buffers disagree with the ancestor.
This means that regions that have status prefer-A or prefer-B will be
skipped over.  A value of nil means show all regions."
      :type 'boolean :local #t
      :group 'ediff-merge)

    (define-custom ediff-skip-merge-regions-that-differ-from-default #f
      "If t, show only the regions that have not been changed by the user.
A region is considered to have been changed if it is different from the current
default (`default-A', `default-B', `combined') and it hasn't been marked as
`prefer-A' or `prefer-B'.
A region is considered to have been changed also when it is marked as
`prefer-A', but is different from the corresponding difference region in
Buffer A or if it is marked as `prefer-B' and is different from the region in
Buffer B."
      :type 'boolean :local #t
      :group 'ediff-merge)

    ;; `ediff-merge-changed-from-default-p' (`:341', placed up: `:104'
    ;; and `:184' call it).

    ;; Check if the non-preferred merge has been modified since originally
    ;; set. This affects only the regions that are marked as default-A/B or
    ;; combined. If PREFERS-TOO is non-nil, then look at the regions marked
    ;; as prefers-A/B as well.
    (define (ediff-merge-changed-from-default-p diff-num . rest)
      (let ((prefers-too (if (pair? rest) (car rest) #f)))
        (let ((reg-A ((*ediff-get-region-contents-function*)
                      diff-num 'A (ediff-control-buffer)))
              (reg-B ((*ediff-get-region-contents-function*)
                      diff-num 'B (ediff-control-buffer)))
              (reg-C ((*ediff-get-region-contents-function*)
                      diff-num 'C (ediff-control-buffer)))
              (state-of-merge (ediff-get-state-of-merge diff-num)))
          ;; if region was edited since it was first set by default
          (or (and (string=? state-of-merge "default-A")
                   (not (string=? reg-A reg-C)))
              (and (string=? state-of-merge "default-B")
                   (not (string=? reg-B reg-C)))
              (and (string=? state-of-merge "combined")
                   (not (string=? (ediff-get-combined-region diff-num) reg-C)))
              (and prefers-too
                   (string=? state-of-merge "prefer-A")
                   (not (string=? reg-A reg-C)))
              (and prefers-too
                   (string=? state-of-merge "prefer-B")
                   (not (string=? reg-B reg-C)))))))

    ;; Check if there is no clash between the ancestor and one of the
    ;; variants. If it is not a merge job then return true.
    (define (ediff-merge-region-is-non-clash n)
      (if (ediff-merge-job)
          (string-match "prefer" (or (ediff-get-state-of-merge n) ""))
          #t))

    ;; If ediff-show-clashes-only, check if there is no clash between the
    ;; ancestor and one of the variants.
    (define (ediff-merge-region-is-non-clash-to-skip n)
      (and (ediff-merge-job)
           (ediff-show-clashes-only)
           (ediff-merge-region-is-non-clash n)))

    ;; If ediff-skip-changed-regions, check if the merge region differs
    ;; from the current default. If a region is different from the default,
    ;; it means that the user has made determination as to how to merge for
    ;; this particular region.
    (define (ediff-skip-merge-region-if-changed-from-default-p n)
      (and (ediff-merge-job)
           (ediff-skip-merge-regions-that-differ-from-default)
           (ediff-merge-changed-from-default-p n 'prefers-too)))

    (define (ediff-get-combined-region n)
      (let ((pattern-list (ediff-combination-pattern))
            (combo-region "")
            (err-msg
             "ediff-combination-pattern: Invalid format. Please consult the documentation")
            (region-delim #f)
            (region-spec #f))
        (if (< (length pattern-list) 5)
            (error err-msg))
        (while-e (> (length pattern-list) 2)
          (set! region-delim (nth 0 pattern-list))
          (set! region-spec (nth 1 pattern-list))
          (or (and (string? region-delim) (memq region-spec '(A B Ancestor)))
              (error err-msg))
          (guard (ex (else #f))
            (set! combo-region
                  (concat combo-region
                          region-delim "\n"
                          ((*ediff-get-region-contents-function*)
                           n region-spec (ediff-control-buffer)))))
          (set! pattern-list (cdr (cdr pattern-list))))
        (set! region-delim (nth 0 pattern-list))
        (or (string? region-delim)
            (error err-msg))
        ;; The C's last `setq' is the function's value; a Scheme `set!'
        ;; answers the unspecified value, so the value is named.
        (set! combo-region (concat combo-region region-delim "\n"))
        combo-region))

    ;; `ediff-combine-diffs' (`:301', placed up: `ediff-do-merge' calls
    ;; it).
    ;;
    ;; N here is the user's region number. It is 1+ what Ediff uses
    ;; internally.
    (define-command (ediff-combine-diffs . rest)
      ;; "Combine Nth diff regions of buffers A and B and place the
      ;; combination in C. N is a prefix argument. If nil, combine the
      ;; current difference regions. Combining is done according to the
      ;; specifications in variable `ediff-combination-pattern'."
      (interactive (list (current-prefix-arg)))
      (let* ((n (if (pair? rest) (car rest) #f))
             (batch-invocation (and (pair? rest) (pair? (cdr rest))
                                    (cadr rest)))
             (n (if (number? n) (- n 1) (ediff-current-difference)))
             (reg-combined (ediff-get-combined-region n)))
        ((*ediff-copy-diff-function*) n #f 'C batch-invocation reg-combined)
        (or batch-invocation
            ((*ediff-jump-to-difference-function*) (+ 1 n)))))

    (define (ediff-set-state-of-diff-in-all-buffers n ctl-buf)
      (let ((regA ((*ediff-get-region-contents-function*) n 'A ctl-buf))
            (regB ((*ediff-get-region-contents-function*) n 'B ctl-buf))
            (regC ((*ediff-get-region-contents-function*) n 'C ctl-buf)))
        (cond ((and (string=? regA regB) (string=? regA regC))
               (ediff-set-state-of-diff n 'A "=diff(B)")
               (ediff-set-state-of-diff n 'B "=diff(C)")
               (ediff-set-state-of-diff n 'C "=diff(A)"))
              ((string=? regA regB)
               (ediff-set-state-of-diff n 'A "=diff(B)")
               (ediff-set-state-of-diff n 'B "=diff(A)")
               (ediff-set-state-of-diff n 'C #f))
              ((string=? regA regC)
               (ediff-set-state-of-diff n 'A "=diff(C)")
               (ediff-set-state-of-diff n 'C "=diff(A)")
               (ediff-set-state-of-diff n 'B #f))
              ((string=? regB regC)
               (ediff-set-state-of-diff n 'C "=diff(B)")
               (ediff-set-state-of-diff n 'B "=diff(C)")
               (ediff-set-state-of-diff n 'A #f))
              ((string=? regC (ediff-get-combined-region n))
               (ediff-set-state-of-diff n 'A #f)
               (ediff-set-state-of-diff n 'B #f)
               (ediff-set-state-of-diff n 'C "=diff(A+B)"))
              (else (ediff-set-state-of-diff n 'A #f)
                    (ediff-set-state-of-diff n 'B #f)
                    (ediff-set-state-of-diff n 'C #f)))))

    (define (ediff-set-state-of-all-diffs-in-all-buffers ctl-buf)
      (let ((n 0))
        (while-e (< n (ediff-number-of-differences))
          (ediff-set-state-of-diff-in-all-buffers n ctl-buf)
          (set! n (+ 1 n)))))

    (define (ediff-set-merge-mode)
      (normal-mode #t)
      (remove-hook *write-file-functions* ediff-set-merge-mode #t))

    ;; Go over all diffs starting with DIFF-NUM and copy regions into
    ;; buffer C according to the state of the difference. Since
    ;; `ediff-copy-diff' refuses to copy identical diff regions, there is
    ;; no need to optimize `ediff-do-merge' any further.
    ;;
    ;; If re-merging, change state of merge in all diffs starting with
    ;; DIFF-NUM, except those where the state is prefer-* or where it is
    ;; `default-*' or `combined' but the buf C region appears to be
    ;; modified since last set by default.
    (define (ediff-do-merge diff-num . rest)
      (let ((remerging (if (pair? rest) (car rest) #f)))
        (if (< diff-num 0) (set! diff-num 0))
        (let ((n diff-num)
              (do-not-copy #f)
              (state-of-merge #f))
          (while-e (< n (ediff-number-of-differences))
            (set! do-not-copy #f)       ; reset after each cycle
            (if (= (mod n 10) 0)
                (message "%s buffers A & B into C ... region %d of %d"
                         (if remerging "Re-merging" "Merging")
                         n
                         (ediff-number-of-differences)))
            (set! state-of-merge (ediff-get-state-of-merge n))
            (when remerging
              ;; if region was edited since it was first set by default
              (if (or (ediff-merge-changed-from-default-p n)
                      ;; was preferred
                      (string-match "prefer" state-of-merge))
                  ;; then ignore
                  (set! do-not-copy #t))
              ;; change state of merge for this diff, if necessary
              (if (and (string-match "\\(default\\|combined\\)" state-of-merge)
                       (not do-not-copy))
                  (ediff-set-state-of-merge
                   n (format "%S" (ediff-default-variant)))))
            ;; state-of-merge may have changed via
            ;; `ediff-set-state-of-merge', so check it once again
            (set! state-of-merge (ediff-get-state-of-merge n))
            (or do-not-copy
                (if (string=? state-of-merge "combined")
                    ;; use n+1 because `ediff-combine-diffs' works via
                    ;; user numbering of diffs, which is 1+ to what Ediff
                    ;; uses internally
                    (ediff-combine-diffs (+ 1 n) 'batch)
                    ((*ediff-copy-diff-function*)
                     n (if (string-match "-A" state-of-merge) 'A 'B)
                     'C 'batch)))
            (set! n (+ 1 n)))
          (message "Merging buffers A & B into C ... Done"))))

    (define-command (ediff-re-merge)
      ;; "Remerge unmodified diff regions using a new default. Start
      ;; with the current region."
      (interactive '())
      (let* ((default-variant-alist
              (list (list "default-A") (list "default-B") (list "combined")))
             (actual-alist
              (delete (list (symbol-name (ediff-default-variant)))
                      default-variant-alist)))
        (ediff-default-variant
         (intern
          (completing-read
           (format-message "Current merge default is `%S'.  New default: "
                           (ediff-default-variant))
           actual-alist #f 'must-match)))
        (ediff-do-merge (ediff-current-difference) 'remerge)
        ((*ediff-recenter-function*))))

    (define-command (ediff-shrink-window-C . rest)
      ;; "Shrink window C to just one line. With a prefix argument,
      ;; returns window C to its normal size. Used only for merging
      ;; jobs."
      (interactive (list (current-prefix-arg)))
      (let ((arg (if (pair? rest) (car rest) #f)))
        (if (not (ediff-merge-job-value))
            (user-error
             "ediff-shrink-window-C can be used only for merging jobs"))
        (cond ((eq? arg '-) (set! arg -1))
              ((not (number? arg)) (set! arg #f)))
        (cond ((not arg)
               ;; The C's `let' of `ediff-merge-window-share' shadows the
               ;; buffer-local during the recenter; the slot is set and
               ;; restored here, which is what a dynamic binding of a
               ;; buffer-local means while `ediff-recenter' runs in the
               ;; control buffer.
               (let ((saved (ediff-merge-window-share))
                     (value (if (< (window-height (ediff-window-C)) 3)
                                (ediff-merge-window-share)
                                0)))
                 (dynamic-wind
                   (lambda () #f)
                   (lambda ()
                     (set!ediff-merge-window-share value)
                     (set!ediff-window-config-saved "") ; force redisplay
                     ((*ediff-recenter-function*) 'no-rehighlight))
                   (lambda () (set!ediff-merge-window-share saved)))))
              ((and (< arg 0) (> (window-height (ediff-window-C)) 2))
               (set!ediff-merge-window-share
                (* (ediff-merge-window-share) 0.9))
               (set!ediff-window-config-saved "") ; force redisplay
               ((*ediff-recenter-function*) 'no-rehighlight))
              ((and (> arg 0) (> (window-height ediff-window-A) 2))
               (set!ediff-merge-window-share
                (* (ediff-merge-window-share) 1.1))
               (set!ediff-window-config-saved "") ; force redisplay
               ((*ediff-recenter-function*) 'no-rehighlight)))))

    ;; Checks if the region in buff C looks like a combination of the
    ;; regions in buffers A and B. Return a list (reg-a-beg reg-a-end
    ;; reg-b-beg reg-b-end). These refer to where the delimiters for
    ;; region A, B, Ancestor start and end in buffer C.
    (define (ediff-looks-like-combined-merge region-num)
      (if (ediff-merge-job-value)
          (let ((combined (string-match (regexp-quote "(A+B)")
                                        (or (ediff-get-state-of-diff
                                             region-num 'C)
                                            "")))
                (mrgreg-beg ((*ediff-get-diff-posn-function*)
                             'C 'beg region-num))
                (mrgreg-end ((*ediff-get-diff-posn-function*)
                             'C 'end region-num))
                (pattern-list (ediff-combination-pattern))
                (delim #f) (reg-beg #f) (reg-end #f) (delim-regs-list '()))
            (if combined
                (ediff-with-current-buffer
                    (ediff-buffer-C)
                  (lambda ()
                    (while-e pattern-list
                      (goto-char mrgreg-beg)
                      (set! delim (nth 0 pattern-list))
                      (search-forward delim mrgreg-end 'noerror)
                      (set! reg-beg (match-beginning 0))
                      (set! reg-end (match-end 0))
                      (if (and reg-beg reg-end)
                          (set! delim-regs-list
                                ;; in reverse
                                (cons reg-end (cons reg-beg delim-regs-list))))
                      (if (> (length pattern-list) 1)
                          (set! pattern-list (cdr (cdr pattern-list)))
                          (set! pattern-list #f))))))
            (reverse delim-regs-list))
          #f))

    ;; The seams this library fills for the libraries below it.
    ;; `ediff-diff.el' reads the default variant and asks whether a
    ;; region looks combined; both are ediff-merg's in Emacs.
    (*ediff-default-variant-function* (lambda () (ediff-default-variant)))
    (*ediff-looks-like-combined-merge-function* ediff-looks-like-combined-merge)))
