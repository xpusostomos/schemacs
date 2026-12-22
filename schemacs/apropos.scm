(define-library (schemacs apropos)
  ;; GNU Emacs's `lisp/apropos.el': the pattern machinery of Apropos -
  ;; `apropos-read-pattern', `apropos-parse-pattern' and the variables
  ;; they leave for a caller's scan.
  ;;
  ;; **Only that half is carried**, and what is not is named here so the
  ;; next reader does not have to guess:
  ;;
  ;;   * **The scanning commands** - `apropos', `apropos-command',
  ;;     `apropos-value', `apropos-local-value', `apropos-documentation',
  ;;     `apropos-library', `apropos-variable', `apropos-user-option'
  ;;     and `apropos-internal'. They all walk `Vobarray' with
  ;;     `mapatoms', and this tree has no obarray: it keeps registries
  ;;     (`*command-table*', `custom-variable-names', `face-list',
  ;;     `custom-group-names') and each command has to walk the one it
  ;;     means. `customize-apropos' (`schemacs cus-edit') is the first
  ;;     such caller and walks its three.
  ;;   * **`apropos-mode'**, its keymap, its button types and faces, and
  ;;     `apropos-follow' - they need the output format of the scans
  ;;     above.
  ;;   * **The scoring machinery** (`apropos-score-*',
  ;;     `apropos-accumulator', `apropos-files-scanned',
  ;;     `apropos-sort-by-scores', `apropos-documentation-check-elc-file'
  ;;     and the `apropos-documentation' file scan), which exists to
  ;;     rank `apropos-internal''s findings.
  ;;
  ;; The carried functions are Emacs's, line for line. `apropos-synonyms'
  ;; is a `defvar' there, so it is a plain variable here with the
  ;; tree's mutability mark; the six state variables are `setq'ed by
  ;; `apropos-parse-pattern' itself, which is what keeps the compiler
  ;; from folding them.

  (export apropos-synonyms
          apropos-pattern apropos-pattern-quoted apropos-regexp
          apropos-words apropos-all-words apropos-all-words-regexp
          apropos-words-to-regexp apropos-parse-pattern
          apropos-read-pattern)

  (import
    (scheme base)
    (only (schemacs fns)
      concat copy-sequence identity mapconcat string-equal)
    (only (schemacs subr)
      delete-dups delq split-string user-error)
    (only (schemacs search) regexp-quote)
    (only (schemacs minibuffer) read-from-minibuffer))

  (begin

    (define apropos-synonyms
      ;; GNU Emacs's `apropos-synonyms' (`apropos.el:198').
      ;;--------------------------------------------------------------
      '(("find" "open" "edit")
        ("kill" "cut")
        ("yank" "paste")
        ("region" "selection")))
    ;; a user `setq' is the point of it; mark it mutable for the compiler
    (set! apropos-synonyms apropos-synonyms)

    (define apropos-pattern #f)
    ;; ^ "Apropos pattern as entered by user."
    (define apropos-pattern-quoted #f)
    ;; ^ "Apropos pattern passed through `regexp-quote'."
    (define apropos-words '())
    ;; ^ "Current list of apropos words extracted from `apropos-pattern'."
    (define apropos-all-words '())
    ;; ^ "Current list of words and synonyms."
    (define apropos-regexp #f)
    ;; ^ "Regexp used in current apropos run."
    (define apropos-all-words-regexp #f)
    ;; ^ "Regexp matching `apropos-all-words'."

    (define (apropos-words-to-regexp words wild)
      ;; GNU Emacs's `apropos-words-to-regexp' (`apropos.el:342'):
      ;; "Return a regexp matching any two of the words in WORDS."
      ;;--------------------------------------------------------------
      (let ((words (delete-dups (copy-sequence words))))
        (if (null? (cdr words))
            (car words)
            (mapconcat
             (lambda (w)
               (concat "\\(?:" w "\\)" ; parens for synonyms
                       wild "\\(?:"
                       (mapconcat identity (delq w (copy-sequence words)) "\\|")
                       "\\)"))
             words
             "\\|"))))

    (define (apropos-read-pattern subject)
      ;; GNU Emacs's `apropos-read-pattern' (`apropos.el:360'): "Read an
      ;; apropos pattern, either a word list or a regexp." The Elisp's
      ;; `read-string' is `read-from-minibuffer''s one-argument form, as
      ;; elsewhere in this tree.
      ;;--------------------------------------------------------------
      (let ((pattern
             (read-from-minibuffer
              (concat "Search for " subject " (word list or regexp): "))))
        (if (string-equal (regexp-quote pattern) pattern)
            ;; Split into words
            (let ((words (split-string pattern "[ \t]+" #t)))
              (if (pair? words) words (user-error "No word list given")))
            pattern)))

    (define (apropos-parse-pattern pattern . rest)
      ;; GNU Emacs's `apropos-parse-pattern' (`apropos.el:375'):
      ;; "Rewrite a list of words to a regexp matching all permutations.
      ;; If PATTERN is a string, that means it is already a regexp.
      ;; MULTILINE-P, if non-nil, means produce a regexp that will match
      ;; the words even if separated by newlines. This updates variables
      ;; `apropos-pattern', `apropos-pattern-quoted', `apropos-regexp',
      ;; `apropos-words', and `apropos-all-words-regexp'."
      ;;
      ;; "We don't actually make a regexp matching all permutations.
      ;; Instead, for e.g. "a b c", we make a regexp matching any
      ;; combination of two or more words like this: (a|b|c).*(a|b|c)
      ;; which may give some false matches, but as long as it also gives
      ;; the right ones, that's ok."
      ;;--------------------------------------------------------------
      (let ((multiline-p (and (pair? rest) (car rest))))
        (set! apropos-words '())
        (set! apropos-all-words '())
        (if (pair? pattern)
            (begin
              (set! apropos-pattern (mapconcat identity pattern " "))
              (set! apropos-pattern-quoted (regexp-quote apropos-pattern))
              (for-each
               (lambda (word)
                 (let ((s word) (a word))
                   ;; Emacs's `while syn': a matching synonym list ends
                   ;; the walk, a non-matching one steps to the next.
                   (let loop ((syn apropos-synonyms))
                     (when (pair? syn)
                       (if (member word (car syn))
                           (begin
                             (set! a (mapconcat identity (car syn) "\\|"))
                             (when (member word (cdr (car syn)))
                               (set! s a)))
                           (loop (cdr syn)))))
                   (set! apropos-words (cons s apropos-words))
                   (set! apropos-all-words (cons a apropos-all-words))))
               pattern)
              (set! apropos-all-words-regexp
                    (apropos-words-to-regexp apropos-all-words
                                             ;; The [^b-a] trick matches any
                                             ;; character including a newline.
                                             (if multiline-p "[^b-a]+?" ".+")))
              (set! apropos-regexp
                    (apropos-words-to-regexp apropos-words
                                             (if multiline-p "[^b-a]*?" ".*?"))))
            (begin
              (set! apropos-pattern-quoted (regexp-quote pattern))
              (set! apropos-all-words-regexp pattern)
              (set! apropos-pattern pattern)
              (set! apropos-regexp pattern)))
        ;; Emacs's `(setq apropos-regexp ...)' is the function's value,
        ;; which `xref-apropos-regexp' relies on; `set!' answers the
        ;; unspecified value here.
        apropos-regexp))))
