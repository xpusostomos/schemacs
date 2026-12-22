(define-library (schemacs isearch)
  ;; This library mirrors GNU Emacs's `isearch.el': the incremental
  ;; search - `isearch-forward' (C-s) and `isearch-backward' (C-r), the
  ;; search string as it is typed, the states DEL takes back, and the
  ;; message in the echo area.
  ;;
  ;; It is a command that reads its own keys rather than going through the
  ;; command loop, exactly as Emacs's isearch does: isearch is entered by
  ;; one command and reads keys until a key ends it, so each of its keys
  ;; is handled here rather than dispatched from a keymap.
  ;;
  ;; It publishes `*search-highlight*' (which lives with the display,
  ;; `(schemacs xdisp)') so that what it found is drawn - the same
  ;; fact that GNU Emacs records as the `isearch' and `lazy-highlight'
  ;; faces on the match. Keeping those two in step is the one thing here
  ;; that nothing else would notice going wrong, which is why
  ;; `tools/pty-check.py isearch-highlight' exists.
  ;;
  ;; The faces themselves are the display's to merge, and they must be
  ;; merged *over* the face already in effect: in Emacs they arrive as an
  ;; overlay's face and `face_at_buffer_position' merges them with the
  ;; text property's, so a font-locked word inside a match keeps its
  ;; colour. `draw-match' does that merge; a match drawn in the search
  ;; face alone loses the font-lock colour under it, and
  ;; `pgtk-tests.scm'"'"'s "a search match keeps the face colour that was
  ;; under it" is the check that catches it.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
 (only (schemacs insdel) *after-change-functions*)
    ;; `kbd' - see `character.sld''s export note for why it is there
    ;; `char-meta' is needed to fold an ESC prefix: a terminal sends
    ;; `M-p` as ESC and `p`, and the search reads below
    ;; `read_key_sequence`, so the folding is its own (see
    ;; `isearch-read-key`).
    (only (schemacs character) kbd char-meta)
    (scheme base)
    (scheme char)
    (scheme case-lambda)
    ;; `isearch-tool-bar-image` is Emacs's `(eval (tool-bar--image-expression ...))`;
    ;; the helper is `(schemacs image)`'s (see the note there -
    ;; `tool-bar.scm` imports this library, so the import cannot run the
    ;; other way). Emacs's one-argument `eval` evaluates in the current
    ;; environment; Guile's one-argument `eval` is `(guile)`'s - not
    ;; `(scheme eval)`'s, whose `eval` wants an explicit environment.
    (only (guile) current-module eval)
    (only (schemacs image) tool-bar--image-expression)
    ;; `caddr' and `cadddr' are `(scheme cxr)'s, not `(scheme base)''s.
    ;; Without this the file loads and the failure waits for the first
    ;; search that reads a match: "Unbound variable: caddr" at run time,
    ;; which is the class of bug this project keeps meeting.
    (only (scheme cxr) caddr cadddr)
    ;; isearch reads its keys itself, but through the command loop's read:
    ;; a key is whatever `read-key-event' answers, which is the display's
    ;; event when nothing was pushed back and an event put back on
    ;; `*unread-command-events*' when something was. Reading through it is
    ;; what lets the search give the key that ended it back to the loop.
    (only (schemacs keyboard)
          *unread-command-events* read-key-event read-wait-ms
          ;; `read_key_sequence`'s function-key translation, which the
          ;; command loop's `dispatch-key` applies and the search's own
          ;; read must apply for itself: a Gtk Return is the *symbol*
          ;; `return`, and without this the search never saw the RET
          ;; branch (see `isearch-read-key`).
          function-key-translate)
    ;; `char-alt' is the event model's, in `character.sld': the lowest
    ;; of the six modifier bits, `lisp.h''s `CHAR_ALT', which is the
    ;; boundary between a plain character event and a modified one.
    (only (schemacs subr) char-alt add-to-history
          ;; `split-string` is what `word-search-regexp` splits the words
          ;; with (Emacs's is in subr.el), and `error-message-string`
          ;; renders the regexp engine's complaint for `isearch-error`.
          split-string error-message-string)
    ;; `mapconcat` joins the quoted words back with the separator regexp
    ;; - `fns.c`'s, and `word-search-regexp`'s own dependency.
    (only (schemacs fns) mapconcat mapc)
    ;; `string-prefix?` is SRFI-13's; `(scheme base)` does not export it.
    (only (srfi srfi-13) string-prefix?)
    ;; The search ring's strings carry their case folding as a text
    ;; property - Emacs's `isearch-string-propertize' - so `propertize'
    ;; (editfns.c) and the two readers are isearch.el's own dependencies.
    (only (schemacs editfns) propertize goto-char save-excursion point eobp bobp)
    (only (schemacs textprop) get-text-property text-properties-at
          text-property-not-all invisible-p next-single-property-change)
    (only (schemacs marker) markerp marker-position)
    ;; `search-ring-max' is a defcustom, and `define-custom' is how this
    ;; tree declares one.
    (only (schemacs custom) define-custom)
    (only (schemacs core syntax-macros) push dolist while-e when-e)
    ;; `isearch-update-ring' binds it, as the C does.
    (only (schemacs minibuf) *history-delete-duplicates*)
    ;; `define-key' and the global map: the keys C-s and C-r are stated
    ;; here, beside the commands they run.
    (only (schemacs keymap)
         define-key make-sparse-keymap
         *default-keymap*)
    ;; `make-buffer-string` is `editfns.c:1561`'s and is
    ;; `intervals.scm`'s - it must live below `search.scm`, which
    ;; calls it and cannot import `editfns.scm` (2026-10-13).
    (only (schemacs intervals) make-buffer-string)
    
    ;; The searches now go through `search.c`'s regexp primitives, as
    ;; Emacs's `isearch-search-fun-default` does for BOTH modes (the
    ;; literal one searches `(regexp-quote string)`): `re-search-forward`
    ;; and `re-search-backward` move point and set the match data, which
    ;; is what the highlight and `isearch-other-end` read.
    ;; `string-search-forward` stays: it is the fast literal string
    ;; search of `minibuffer-lazy-highlight-setup`'s path? No - the lazy
    ;; highlight reads through `string-match` below, so it is gone.
    (only (schemacs search)
          re-search-forward re-search-backward regexp-quote looking-at
          string-match string-match-p match-beginning match-end
          save-match-data)
    ;; `minibuffer-lazy-highlight-setup' is isearch.el's and needs the
    ;; minibuffer it watches; no library imports isearch, so it can be
    ;; imported here.
    (only (schemacs minibuffer)
          *minibuffer-exit-hook* minibuffer-contents minibufferp)
    ;; `frame-selected-window' and `window-buffer' are the window whose
    ;; matches the lazy highlighter covers, and which it asks for its top
    ;; and bottom - `isearch-lazy-highlight-update''s bounds.
    (only (schemacs frame)
         *current-frame* current-editor frame-selected-window
         set!frame-message window-buffer
         ;; `isearch-done` says "Mark saved where search started" only
         ;; when no prompt is up - Emacs's `(> (minibuffer-depth) 0)`,
         ;; which this tree has no depth for; the echo area being in use
         ;; is the same condition, spelled the way `push-mark` spells it.
         *echo-area-buffer*
          )
    (only (schemacs command) call-interactively define-command
          quit-condition?
          ;; The commands' `(interactive (list (current-prefix-arg)))`:
          ;; a prefix makes C-s a regexp search and C-M-s a literal one,
          ;; as Emacs's "P" specs do.
          current-prefix-arg)
    ;; `isearch-describe-mode` is `(describe-function 'isearch-forward)`.
    (only (schemacs help-fns) describe-function)
    (only (schemacs simple)
         current-kill word-char?
         ;; `isearch-done` ends by PUSHING the mark, not setting it -
         ;; `(push-mark isearch-opoint t)` (`isearch.el:1539`) - and by
         ;; asking whether the region is already active.
         push-mark
          )
    ;; `render!' redraws after each key; `window-start' and `window-end'
    ;; are the range the lazy highlighter covers - the window, which is
    ;; what GNU Emacs's `lazy-highlight-buffer' nil means.
    (only (schemacs xdisp)
         render! window-end window-start force-mode-line-update)
    ;; The highlight is an *overlay* now - `isearch-highlight' makes one
    ;; and puts the `isearch' face on it - which is GNU Emacs's mechanism
    ;; and the reason a font-locked word keeps its colour inside a match:
    ;; the display merges an overlay's face over the text property's.
    (only (schemacs buffer)
          current-buffer delete-overlay make-overlay move-overlay overlay-put
          overlays-at next-overlay-change overlay-get overlay-start
          overlay-end overlay-buffer
          ;; the two `isearch-done` reads for its mark block
          transient-mark-mode-value mark-active
          ;; `FETCH_CHAR` (`buffer.h`) - the raw read of a named
          ;; buffer. It has no Lisp name, and it was the engine's
          ;; until 2026-10-13.
          fetch-char set-point buffer-pt buffer-beg buffer-z
          ;; The buffer-local swap the tool bar does for a search:
          ;; `setq-local`, `local-variable-p` and
          ;; `kill-local-variable` (`isearch.el:1309`, `:1507`).
          set-buffer-local-value! buffer-local-value
          local-variable-p kill-local-variable with-current-buffer
          ;; `search.c` binds `case-fold-search` around every search; the
          ;; variable is buffer.c's, and the regexp engine reads it.
          *case-fold-search*)
    )

  (export
   *search-upper-case* *search-slow-speed* *search-slow-window-lines*
   isearch-no-upper-case-p search-default-mode
   *search-case-fold?* *search-pattern* isearch isearch-backward
   isearch-forward isearch-message isearch-pop-state isearch-pop-to-success
   isearch-repeat isearch-search! isearch-word-at-point
   ;; The search step as `isearch-repeat` runs it: from point, no backup.
   ;; Exported for the tests that pin where a search leaves point.
   isearch-search-from-point isearch-search-from-point!
   ;; The search mode and its commands: C-M-s/C-M-r, the word and symbol
   ;; commands, and the toggles the search's own key loop runs.
   isearch-forward-regexp isearch-backward-regexp
   isearch-forward-word isearch-forward-symbol
   word-search-regexp isearch-symbol-regexp
   isearch-toggle-regexp isearch-toggle-word isearch-toggle-symbol
   isearch-toggle-case-fold
   ;; The pattern a search runs - Emacs's `isearch-search-fun-default` -
   ;; exported for the tests that pin the mode's regexp.
   isearch-search-fun-default isearch-search-regexp isearch-search-string
   isearch--describe-regexp-mode
   ;; The search ring (`isearch.el:253'), and the reason `C-s C-s`
   ;; searches for the last search: a variable a session can read, as
   ;; Emacs's is.
   search-invisible search-ring search-ring-yank-pointer *search-ring-max*
   ;; The hidden-text filter (`isearch.el:3795-3932'): what `search-invisible'
   ;; means to a search - the opened overlays, and the range test
   ;; magit-section and `isearch-filter-visible` ask.
   isearch-range-invisible isearch-filter-visible
   *isearch-filter-predicate* isearch-filter-predicate
   set!isearch-filter-predicate
   isearch-clean-overlays isearch-open-necessary-overlays
   isearch-open-overlay-temporary isearch-close-unnecessary-overlays
   isearch-intersects-p isearch-opened-overlays isearch-hidden
   isearch-hide-immediately
   regexp-search-ring regexp-search-ring-yank-pointer
   *regexp-search-ring-max*
   isearch-error isearch-update-ring isearch-ring-adjust1
   minibuffer-lazy-highlight-setup
   ;; the highlighting, which `replace.sld' runs for query-replace
   *search-highlight* *isearch-lazy-highlight* *lazy-highlight-cleanup*
   isearch-highlight isearch-dehighlight
   isearch-lazy-highlight-match isearch-lazy-highlight-update
   lazy-highlight-cleanup
   ;; The tool bar the search puts up (`isearch.el:800-855`) and the
   ;; command its Help button runs.
   isearch-tool-bar-map isearch-tool-bar-image isearch-tool-bar-old-map
   isearch-describe-mode
   ;; The running search's state, as Emacs's globals (`isearch.el:860`):
   ;; the tool bar's `:visible` form reads `isearch-string`, and
   ;; `isearch-query-replace` (in `replace.scm`, which imports this
   ;; library) reads all of it.
   isearch-string isearch-success isearch-case-fold-search
   isearch-other-end isearch-regexp isearch-regexp-function
   isearch-string-propertize
   )

  (begin

    ;;----------------------------------------------------------------
    ;; Incremental search
    ;;
    ;; GNU Emacs's `isearch-forward' (C-s) and `isearch-backward' (C-r),
    ;; and mg's isearch(dir): a search that runs again on every key, so
    ;; that the match follows what is being typed. The two references
    ;; agree on the parts that are easy to get wrong, and both were
    ;; checked against the running Emacs:
    ;;
    ;;  - each search runs from the START of the current match, so that
    ;;    extending the pattern re-tries it where the last one began
    ;;    rather than past its end (mg's is_find backs up by the length
    ;;    of the pattern; Emacs reaches the same place by retrying);
    ;;  - point ends at the far end of the match: past it when searching
    ;;    forward, at its start when searching backward. Emacs's
    ;;    `isearch-search-string' says so - "If found, move point to the
    ;;    end of the occurrence" - and mg's forwsrch leaves dot there
    ;;    too;
    ;;  - a search that fails leaves point where it was;
    ;;  - C-s at the last match fails first, and wraps on the NEXT C-s
    ;;    (Emacs's `isearch-wrap-pause' is t by default). mg wraps on the
    ;;    first failing C-s, which is the one place the two differ;
    ;;  - DEL takes back the last thing typed, and C-g while the search
    ;;    is failing takes back characters until it succeeds again; C-g
    ;;    on a successful search abandons it and puts point back where
    ;;    the search started;
    ;;  - leaving the search sets the mark where it started, so there is
    ;;    a way back to it (Emacs's `isearch-done').
    ;;------------------------------------------------------------------

    (define (isearch-message pattern direction success? wrapped? case-fold? point opoint)
      ;; The echo area during a search: GNU Emacs's
      ;; `isearch-message-prefix' followed by the search string. Emacs
      ;; builds the words in lower case and capitalises the first letter,
      ;; so "failing I-search" is shown as "Failing I-search".
      ;;--------------------------------------------------------------
      (let* ((forward? (eq? direction 'forward))
             (over? (and wrapped?
                         (if forward? (< opoint point) (> opoint point))))
             (text (string-append
                    (if success? "" "failing ")
                    (if over? "over" "")
                    (if wrapped? "wrapped " "")
                    (if (and (not success?) (not case-fold?))
                        "case-sensitive " "")
                    ;; "regexp " for a regexp search, "word "/"symbol "
                    ;; for those modes, "" for the default - GNU Emacs's
                    ;; `isearch--describe-regexp-mode` in the prefix.
                    (isearch--describe-regexp-mode isearch-regexp-function)
                    (if forward? "I-search" "I-search backward")
                    ": "
                    pattern
                    ;; `isearch-message`'s tail (`isearch.el`): the reason
                    ;; the search cannot run, in brackets - "I-search:
                    ;;  [No previous search string]". Empty searches are
                    ;; what raise it here.
                    (if isearch-error
                        (string-append " [" isearch-error "]")
                        ""))))
        (string-append (string-upcase (substring text 0 1))
                       (substring text 1))))

    ;;----------------------------------------------------------------
    ;; The search function - `isearch-search-fun-default` and what it
    ;; searches for (`isearch.el:3653`), with `word-search-regexp`
    ;; (`:2217`) and `isearch-symbol-regexp` (`:2344`) under it
    ;;----------------------------------------------------------------
    ;;
    ;; GNU Emacs has ONE search path for both modes: `isearch-regexp`
    ;; picks the pattern and `isearch-regexp-function` (word, symbol)
    ;; rewrites it; a literal search searches `(regexp-quote string)`.
    ;; This tree used to have a separate literal engine and could not
    ;; do regexp searches at all.
    ;;
    ;; **A departure, named**: Emacs's `isearch-search-fun-default`
    ;; reads `isearch-forward` and `this-command` (through
    ;; `isearch--lax-regexp-function-p`); the first is not a variable
    ;; here (its name is the command C-s runs) and the second is not a
    ;; symbol at typing time, so the direction and the lax test are
    ;; arguments. Everything else - the cond that chooses the pattern,
    ;; the search-spaces-regexp binding (not carried: the variable does
    ;; not exist in this tree), the re-search call - is the C's.

    (define (word-search-regexp string lax)
      ;; GNU Emacs's `word-search-regexp` (`isearch.el:2217`):
      ;; "Return a regexp which matches words, ignoring punctuation."
      ;;--------------------------------------------------------------
      (cond
       ((equal? string "") "")
       ((string-match-p "\\`\\W+\\'" string) "\\W+")
       (else
        (string-append
         (if (string-match-p "\\`\\W" string) "\\W+" "\\<")
         (mapconcat regexp-quote (split-string string "\\W+" #t) "\\W+")
         (if (string-match-p "\\W\\'" string) "\\W+"
             (if lax "" "\\>"))))))

    (define (isearch-symbol-regexp string lax)
      ;; GNU Emacs's `isearch-symbol-regexp` (`isearch.el:2344`): "Return
      ;; a regexp which matches STRING as a symbol."
      ;;--------------------------------------------------------------
      (let ((not-word-symbol-re
             ;; "This regexp matches all syntaxes except word and symbol
             ;; syntax." (`\\s$` is the C's own spelling here.)
             "\\(?:\\s-\\|\\s.\\|\\s(\\|\\s)\\|\\s\"\\|\\s\\\\|\\s/\\|\\s$\\|\\s'\\|\\s<\\|\\s>\\|\\s!\\|\\s|\\)+"))
        (cond
         ((equal? string "") "")
         ((string-match-p (string-append "\\`" not-word-symbol-re "\\'")
                           string)
          not-word-symbol-re)
         (else
          (string-append
           (if (string-match-p (string-append "\\`" not-word-symbol-re)
                               string)
               not-word-symbol-re
               "\\_<")
           (mapconcat regexp-quote
                      (split-string string not-word-symbol-re #t)
                      not-word-symbol-re)
           (if (string-match-p (string-append not-word-symbol-re "\\'")
                               string)
               not-word-symbol-re
               (if lax "" "\\_>")))))))

    (define (isearch--regexp-function-prefix regexp-function)
      ;; The `isearch-message-prefix` symbol property Emacs's
      ;; `isearch-define-mode-toggle` puts on the function it defines
      ;; (`isearch.el:2123`). This tree's functions are procedures, not
      ;; symbols with properties, so the two the macro defines are named
      ;; here; a user's own function has no description, as an Emacs one
      ;; without the property has none.
      ;;--------------------------------------------------------------
      (cond ((eq? regexp-function word-search-regexp) "word ")
            ((eq? regexp-function isearch-symbol-regexp) "symbol ")
            (else "")))

    (define (isearch--describe-regexp-mode regexp-function . rest)
      ;; GNU Emacs's `isearch--describe-regexp-mode` (`isearch.el:3496`):
      ;; "Make a string for describing REGEXP-FUNCTION." Answers "" for
      ;; the default mode, the mode's own prefix otherwise.
      ;;--------------------------------------------------------------
      (let ((space-before (and (pair? rest) (car rest)))
            ;; `search-default-mode` is a `define-custom` parameter; the
            ;; value is a call, not the parameter object.
            (default (search-default-mode)))
        (let* ((rf (if (eq? regexp-function #t)
                       word-search-regexp
                       regexp-function))
               (description
                (cond
                 ;; 1. The default search mode, so no description - but
                 ;; not while the default search is failing.
                 ((and (or (and default (equal? default rf))
                           (and (eq? default #t)
                                (eq? default isearch-regexp)))
                       (or isearch-success (not (or rf isearch-regexp))))
                  "")
                 ;; 2. The `isearch-message-prefix` property's value.
                 (rf (isearch--regexp-function-prefix rf))
                 ;; 3. Else if `isearch-regexp', "regexp ".
                 (isearch-regexp "regexp ")
                 ;; 4. Else if in literal mode and the default is not.
                 ((procedure? default) "literal ")
                 ;; 5. Nothing.
                 (else ""))))
          (if (and space-before
                   (< 0 (string-length description))
                   (char=? (string-ref description
                                      (- (string-length description) 1))
                           #\space))
              (string-append
               " " (substring description 0
                              (- (string-length description) 1)))
              description))))

    (define (isearch-search-regexp string lax)
      ;; The pattern `isearch-search-fun-default` searches for:
      ;; `isearch-regexp-function`'s rewrite, else `isearch-regexp`
      ;; itself, else the quoted literal.
      ;;--------------------------------------------------------------
      (cond
       (isearch-regexp-function
        (if (procedure? isearch-regexp-function)
            (isearch-regexp-function string lax)
            (word-search-regexp string lax)))
       (isearch-regexp string)
       (else (regexp-quote string))))

    (define (isearch-search-fun-default direction lax)
      ;; GNU Emacs's `isearch-search-fun-default` (`isearch.el:3653`):
      ;; "Return default functions to use for the search." The returned
      ;; procedure takes STRING BOUND NOERROR, as the C's does - BOUND
      ;; and NOERROR optional, because `nonincremental-search-forward`
      ;; calls it with the string alone.
      ;;--------------------------------------------------------------
      (lambda (string . rest)
        (let ((bound (and (pair? rest) (car rest)))
              (noerror (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
          (let ((regexp (isearch-search-regexp string (and (not bound) lax))))
            (when (and isearch-regexp-function (not bound) lax)
              (set! isearch-adjusted 'lax))
            ((if (eq? direction 'forward) re-search-forward re-search-backward)
             regexp bound noerror)))))

    (define (isearch-search-string direction string bound noerror lax
                                   case-fold?)
      ;; GNU Emacs's `isearch-search-string` (`isearch.el:3682`): "Search
      ;; for the first occurrence of STRING or its translation... If
      ;; found, move point to the end of the occurrence, update the match
      ;; data, and return point." The search runs inside
      ;; `save-excursion` so a failure leaves point where it was, while
      ;; the match data of a success survives the restore - the C's own
      ;; two steps. `translation-table-for-input` is not carried (there
      ;; is no such variable here).
      ;;--------------------------------------------------------------
      (let ((pos1 (save-excursion
                    (parameterize ((*case-fold-search* case-fold?))
                      ((isearch-search-fun-default direction lax)
                       string bound noerror)))))
        (if pos1
            (begin
              (goto-char pos1)
              pos1)
            ;; Emacs answers nil here; a `when` would answer the
            ;; *unspecified* value, which is true, and the caller's
            ;; success test would believe it.
            #f)))

    (define (isearch-error-message ex)
      ;; The `isearch-error` a failed search leaves. GNU Emacs's
      ;; `isearch-search` condition-case splits its handlers: an
      ;; `invalid-regexp` whose message starts "Premature " or
      ;; "Unmatched " (an unfinished regexp being typed) reads
      ;; "incomplete input", and anything else shows its own text. The
      ;; engine here raises `(error "Invalid regexp: ~s" message)`, so
      ;; the wrapper is stripped first.
      ;;--------------------------------------------------------------
      (let ((msg (error-message-string ex)))
        (if (string-prefix? "Invalid regexp: " msg)
            (let ((inner (substring msg (string-length "Invalid regexp: "))))
              (when (string-prefix? "\"" inner)
                (set! inner (substring inner 1)))
              (when (and (< 0 (string-length inner))
                         (char=? (string-ref inner
                                             (- (string-length inner) 1))
                                 #\"))
                (set! inner (substring inner 0
                                       (- (string-length inner) 1))))
              (set! msg inner))
            #f)
        (cond
         ((or (string-prefix? "Unmatched" msg)
              (string-prefix? "Premature" msg))
          "incomplete input")
         (else msg))))

    (define (isearch-effective-case-fold string)
      ;; Emacs's two lines at the top of `isearch-search`
      ;; (`isearch.el:3737`): while `isearch-case-fold-search` is exactly
      ;; `t` and `search-upper-case` is on, an upper-case character in
      ;; the search string - REGEXP characters count too - forces an
      ;; exact-case search. A toggle stores the symbol `yes` instead,
      ;; which is true but not `t`, and so is not recomputed.
      ;;--------------------------------------------------------------
      (if (and (eq? isearch-case-fold-search #t) (*search-upper-case*))
          (isearch-no-upper-case-p string isearch-regexp)
          isearch-case-fold-search))

    (define (isearch-search-core ed direction here lax)
      ;; GNU Emacs's `isearch-search` (`isearch.el:3731`): "Do the search
      ;; with the current search string." HERE is the point to restore
      ;; on failure - Emacs takes it from the top state
      ;; (`isearch--state-point`), which is where the search stood before
      ;; this attempt. A match the filter predicate refuses is retried
      ;; from the match's end (or one character on for an empty match),
      ;; as the C's `retry` loop does (`isearch.el:3743-3759`).
      ;;--------------------------------------------------------------
      (set! isearch-error #f)
      ;; The search functions read the current buffer (`re-search-forward`
      ;; is buffer.c's); ED is the editor the search runs in, so it is made
      ;; current here, as Emacs's isearch runs in the selected window's
      ;; buffer already.
      (with-current-buffer ed
        (let ((fold (isearch-effective-case-fold isearch-string)))
          (set! isearch-case-fold-search fold)
          (let ((found
                 (guard (ex
                         ((quit-condition? ex) (raise ex))
                         (else
                          (set! isearch-error (isearch-error-message ex))
                          (goto-char here)
                          #f))
                   (let retry ()
                     (let ((res
                            (isearch-search-string direction isearch-string
                                                   #f #t lax fold)))
                       (cond
                        ((not res) #f)
                        (((isearch-filter-predicate) (match-beginning 0)
                                                    (match-end 0))
                         res)
                        ((= (match-beginning 0) (match-end 0))
                         (if (if (eq? direction 'forward) (eobp) (bobp))
                             #f
                             (begin
                               (goto-char (+ (point)
                                             (if (eq? direction 'forward)
                                                 1 -1)))
                               (retry))))
                        (else (retry))))))))
            (set! isearch-just-started #f)
            (set! isearch-success (and found #t))
            (if found
                (begin
                  (set! isearch-match-start (match-beginning 0))
                  (set! isearch-match-end (match-end 0))
                  (set! isearch-other-end
                        (if (eq? direction 'forward)
                            isearch-match-start
                            isearch-match-end))
                  #t)
                (begin
                  (goto-char here)
                  #f))))))

    (define (isearch-search-and-update ed pattern direction case-fold? lax)
      ;; GNU Emacs's `isearch-search-and-update` (`isearch.el:2873`):
      ;; what a key that extends the search string runs. Answers the new
      ;; success. The C's outer `when` - `(or isearch-success
      ;; isearch-regexp ...)` - is the gate for a *failing literal*
      ;; search: no character added to a literal can make it match, so it
      ;; is not re-run.
      ;;--------------------------------------------------------------
      (set! isearch-string pattern)
      (set! isearch-case-fold-search case-fold?)
      (let ((here (buffer-pt ed)))
        (if (not (or isearch-success isearch-regexp))
            isearch-success
            ;; "In reverse search, adding stuff at the end may cause
            ;; zero or many more chars to be matched, in the string
            ;; following point. Allow all those possibilities without
            ;; moving point as long as the match does not extend past
            ;; search origin."
            (let ((end (and (not (eq? direction 'forward))
                            (not isearch-adjusted)
                            (with-current-buffer ed
                              (guard (ex
                                      ((quit-condition? ex) (raise ex))
                                      (else #f))
                                (parameterize
                                    ((*case-fold-search*
                                      (isearch-effective-case-fold
                                       pattern)))
                                  (and (looking-at (isearch-search-regexp
                                                    pattern #t))
                                       (match-end 0))))))))
              (if (and end
                       (<= end (min isearch-opoint isearch-barrier)))
                  (begin
                    (set! isearch-success #t)
                    (set! isearch-error #f)
                    (set! isearch-match-start (match-beginning 0))
                    (set! isearch-match-end end)
                    (set! isearch-other-end end)
                    (when (and (eq? isearch-case-fold-search #t)
                               (*search-upper-case*))
                      (set! isearch-case-fold-search
                            (isearch-no-upper-case-p pattern isearch-regexp)))
                    #t)
                  (begin
                    ;; "Do the following before moving point."
                    (when (and isearch-other-end (not isearch-adjusted))
                      (goto-char
                       (if (eq? direction 'forward)
                           isearch-other-end
                           (min isearch-opoint isearch-barrier
                                (+ 1 isearch-other-end)))))
                    (isearch-search-core ed direction here lax)))))))

    (define (isearch-search! ed pattern direction case-fold?)
      ;; `isearch-search-and-update` with the lax rule of the typed path:
      ;; a character typed - or a word yanked in - makes a word search
      ;; lax at its end, which is what `isearch--lax-regexp-function-p`
      ;; says when `this-command` is `isearch-printing-char` or
      ;; `isearch-yank-flag` is set. Both are the same call here.
      ;;--------------------------------------------------------------
      (isearch-search-and-update ed pattern direction case-fold? #t))

    (define (isearch-search-from-point ed pattern direction case-fold?)
      ;; The search a *repeat* runs, from point itself - GNU Emacs's
      ;; `isearch-search` launched from `isearch-repeat`, which searches
      ;; from the barrier, not from the start of the match being
      ;; retried. No backup: a repeated search has no match to retry.
      ;;--------------------------------------------------------------
      (set! isearch-string pattern)
      (set! isearch-case-fold-search case-fold?)
      (isearch-search-core ed direction (buffer-pt ed) #f))

    (define (isearch-search-from-point! ed pattern direction case-fold?)
      ;; `isearch-search-from-point` with `isearch-search!`'s contract:
      ;; move point to the match and answer whether there was one.
      ;;--------------------------------------------------------------
      (isearch-search-from-point ed pattern direction case-fold?))

    (define *search-case-fold?*
      ;; Whether the search in progress folds case, GNU Emacs's
      ;; `isearch-case-fold-search'. The renderer needs it as well as the
      ;; pattern, so that it highlights exactly what the search matched.
      ;;--------------------------------------------------------------
      (make-parameter #t))

    (define *search-pattern*
      ;; The search string of the search in progress, or false when there
      ;; is none: what the renderer highlights matches with. GNU Emacs
      ;; keeps the same thing in `isearch-string'.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define-custom search-invisible 'open
      ;; GNU Emacs's `search-invisible` (`isearch.el:142`): "If t
      ;; incremental search/query-replace can match hidden text. A nil
      ;; value means don't match invisible text. ..." Nothing in this
      ;; tree's search reads it yet - `isearch-range-invisible` and the
      ;; `isearch-filter-predicate` filter are not ported (see
      ;; DEPARTURES) - but magit-section.el's
      ;; `magit-section--open-temporarily` does read it, so the option
      ;; exists with Emacs's value, type and docstring.
      ;;--------------------------------------------------------------
      "If t incremental search/query-replace can match hidden text.
A nil value means don't match invisible text.
When the value is `open', if the text matched is made invisible by
an overlay having a non-nil `invisible' property, and that overlay
has a non-nil property `isearch-open-invisible', then incremental
search will show the hidden text.  (This applies when using `outline.el'
and `hideshow.el'.)

To temporarily change the value for an active incremental search,
use \\<isearch-mode-map>\\[isearch-toggle-invisible].

See also the related option `isearch-hide-immediately'.

See also `reveal-mode' if you want overlays to automatically be opened
whenever point is in one of them."
      :type '(choice (const :tag "Match hidden text" #t)
                     (const :tag "Open overlays" open)
                     (const :tag "Don't match hidden text" #f)))

    (define-custom *search-slow-window-lines* 1
      "Number of lines in slow search display windows.
These are the short windows used during incremental search on slow terminals.
Negative means put the slow search window at the top (normally it's at bottom)
and the value is minus the number of lines."
      :type 'integer)

    (define-custom *search-slow-speed* 1200
      "Highest terminal speed at which to use \"slow\" style incremental search.
This is the style where a one-line window is created to show the line
that the search has reached."
      :type 'integer)

    (define-custom *search-upper-case*
      ;; GNU Emacs's `search-upper-case' (isearch.el): "If non-nil, an
      ;; upper case character (or REGEXP char) in a search string forces
      ;; case insensitive search." perform-replace consults it with
      ;; `isearch-no-upper-case-p' to decide the search's folding.
      ;;--------------------------------------------------------------
       #t
      "If non-nil, upper case chars disable case fold searching.
That is, upper and lower case chars must match exactly.
This applies no matter where the chars come from, but does not
apply to chars in regexps that are prefixed with `\\'.
If this value is `not-yanks', text yanked into the search string
in Isearch mode is always downcased."
      :type '(choice (const :tag "off" nil) (const not-yanks) (other :tag "on" t)))

    (define-custom search-default-mode #f
      ;; GNU Emacs's `search-default-mode` (`isearch.el:277`). The
      ;; toggle macro appends this defcustom's type at load time in
      ;; Emacs; the `:type` here names the three the search itself can
      ;; be, as the C's own comment describes.
      ;;--------------------------------------------------------------
      "Default mode to use when starting isearch.
Value is nil, t, or a function.

If nil, default to literal searches (note that `case-fold-search'
and `isearch-lax-whitespace' may still be applied).
If t, default to regexp searches (as if typing M-r during isearch).

If a function, use that function as an `isearch-regexp-function'.
Example functions (and the keys to toggle them during isearch)
are `word-search-regexp', `isearch-symbol-regexp', and
`char-fold-to-regexp'."
      :type '(choice (const :tag "Literal search" nil)
                     (const :tag "Regexp search" t)
                     (function :tag "Other")))

    ;;----------------------------------------------------------------
    ;; The search ring
    ;;
    ;; GNU Emacs's `search-ring' (`isearch.el:253') and the commands over
    ;; it: `C-s C-s` searches for the ring's car, `M-n`/`M-p` walk the
    ;; ring, and `isearch-done` puts the string that was searched on it.
    ;;------------------------------------------------------------------

    (define search-ring '())
    ;; ^ `(defvar search-ring nil)`: "List of search string sequences."
    ;; A plain variable and not a parameter: nothing `let`-binds it - the
    ;; commands set it - and it outlives every search.

    (define search-ring-yank-pointer #f)
    ;; ^ `(defvar search-ring-yank-pointer nil)`: "Index in
    ;; `search-ring' of last string reused. It is nil if none yet."

    (define-custom *search-ring-max* 16
      "Maximum length of search ring before oldest elements are thrown away."
      :type 'integer)

    (define regexp-search-ring '())
    ;; ^ `(defvar regexp-search-ring nil)`: "List of regular expression
    ;; search string sequences."

    (define regexp-search-ring-yank-pointer #f)
    ;; ^ `(defvar regexp-search-ring-yank-pointer nil)`: "Index in
    ;; `regexp-search-ring' of last string reused. It is nil if none
    ;; yet."

    (define-custom *regexp-search-ring-max* 16
      "Maximum length of regexp search ring before oldest elements are thrown away."
      :type 'integer)

    (define isearch-error #f)
    ;; ^ `(defvar isearch-error nil)`: why the search cannot run, shown in
    ;; brackets after the search string. `C-s C-s` with an empty ring is
    ;; the one this file raises.

    (define (isearch-string-propertize string . properties-arg)
      ;; GNU Emacs's `isearch-string-propertize' (`isearch.el:1572'):
      ;; "Add isearch properties to the isearch string." Those
      ;; properties are how the folding - and the search mode - a search
      ;; was made with travel with the string into the ring and back out
      ;; when it is reused.
      ;;
      ;; PROPERTIES is an explicit plist when the caller has one, and
      ;; otherwise the `isearch-case-fold-search` and
      ;; `isearch-regexp-function` globals, exactly as the C builds
      ;; them. The tree's earlier signature took the folding as its one
      ;; argument; Emacs's takes it from the variable, which is what
      ;; every caller here passes anyway.
      ;;--------------------------------------------------------------
      (let ((properties (if (pair? properties-arg) (car properties-arg) #f)))
        (unless properties
          (set! properties
                (list 'isearch-case-fold-search isearch-case-fold-search))
          (unless isearch-regexp
            (set! properties
                  (append properties
                          (list 'isearch-regexp-function
                                isearch-regexp-function)))))
        (apply propertize string properties)))

    (define (isearch-string-case-fold string)
      ;; The folding recorded on a ring string, or #f when it carries
      ;; none - Emacs's `isearch-update-from-string-properties' tests
      ;; `plist-member' first: a missing property leaves the current
      ;; folding alone, and nil is a value the property can hold.
      ;;--------------------------------------------------------------
      (and (memq 'isearch-case-fold-search (text-properties-at 0 string))
           (get-text-property 0 'isearch-case-fold-search string)))

    (define (isearch-update-ring string . rest)
      ;; GNU Emacs's `isearch-update-ring' (`isearch.el:1562'): "Add
      ;; STRING to the beginning of the search ring. REGEXP if non-nil
      ;; says use the regexp search ring."
      ;;
      ;; The C binds `history-delete-duplicates' to t around
      ;; `add-to-history' and passes KEEP-ALL: an older copy of the same
      ;; string is removed, while the empty string and a repeat of the
      ;; ring's car would still be recorded - the caller has already
      ;; refused the empty case.
      ;;--------------------------------------------------------------
      (let ((regexp (if (pair? rest) (car rest) #f)))
        (parameterize ((*history-delete-duplicates* #t))
          (if regexp
              (set! regexp-search-ring
                    (add-to-history regexp-search-ring
                                    (isearch-string-propertize string)
                                    (*regexp-search-ring-max*)
                                    #t))
              (set! search-ring
                    (add-to-history search-ring
                                    (isearch-string-propertize string)
                                    (*search-ring-max*)
                                    #t))))))

    (define (isearch-ring-adjust1 advance)
      ;; GNU Emacs's `isearch-ring-adjust1' (`isearch.el:3395'): move the
      ;; ring's yank pointer one step and answer the string it lands on,
      ;; or #f for an empty ring.
      ;;
      ;; Answers `(STRING . FOLD)`, FOLD being the recorded folding or #f
      ;; when the string carries none, which is what the caller needs to
      ;; leave its own folding alone.
      ;;--------------------------------------------------------------
      (let ((len (length search-ring)))
        (if (zero? len)
            #f
            (let* ((next (modulo (+ (or search-ring-yank-pointer
                                       (if advance 0 -1))
                                    (if advance -1 1))
                                 len))
                   (string (list-ref search-ring next)))
              (set! search-ring-yank-pointer next)
              (cons string (isearch-string-case-fold string))))))

    ;;----------------------------------------------------------------
    ;; Highlighting what the search found
    ;;
    ;; GNU Emacs's `isearch-highlight' (isearch.el:4016) and the lazy
    ;; highlighter under it. What the search found is recorded as
    ;; *overlays*: the match point is on gets one carrying the `isearch'
    ;; face and priority 1001, and every other match in the window gets
    ;; one carrying `lazy-highlight' and priority 1000. The display is told
    ;; nothing - it reads those faces like any others, through
    ;; `attrs-at-buffer-position', which merges an overlay's face *over*
    ;; the text property's.
    ;;
    ;; That merge is the point of doing it this way. The previous
    ;; arrangement published the search string to the renderer, which
    ;; searched each drawn row again and painted the match in the search
    ;; face *alone* - so every font-lock face under a match was wiped out
    ;; for as long as the search lasted, and a match spanning a line break
    ;; was not drawn at all (a row-by-row search cannot see one).
    ;;------------------------------------------------------------------

    (define-custom *search-highlight* #t
      "Non-nil means incremental search highlights the current match."
      :type 'boolean)
    ;; ^ GNU Emacs's `search-highlight' (isearch.el:200), t by default:
    ;; "Non-nil means highlight the current match during search."

    (define-custom *isearch-lazy-highlight* #t
      "Controls the lazy-highlighting during incremental search.
When non-nil, all text currently visible on the screen
matching the current search string is highlighted lazily
(see `lazy-highlight-initial-delay' and `lazy-highlight-interval').
However, if `lazy-highlight-buffer' is non-nil, all text in the
entire buffer matching the search string is highlighted lazily.
The highlighting uses the `lazy-highlight' face.

When multiple windows display the current buffer, the
highlighting is displayed only on the selected window, unless
this variable is set to the symbol `all-windows'."
      :type '(choice (const :tag "Off" nil) (const :tag "On, and applied to current window" t) (const :tag "On, and applied to all windows" all-windows)) :group 'lazy-highlight)
    ;; ^ GNU Emacs's `isearch-lazy-highlight' (isearch.el:345), t by
    ;; default: "Non-nil means highlight all matches of the current
    ;; search string."

    (define-custom *lazy-highlight-cleanup* #t
      "Controls whether to remove extra highlighting after a search.
If this is nil, extra highlighting can be \"manually\" removed with
\\[lazy-highlight-cleanup]."
      :type 'boolean :group 'lazy-highlight)
    ;; ^ GNU Emacs's `lazy-highlight-cleanup' (isearch.el:329), t by
    ;; default: "If non-nil, remove lazy highlighting when no search
    ;; string is active."

    (define isearch-overlay (make-parameter #f))
    ;; ^ GNU Emacs's `isearch-overlay': "Overlay for highlighting the
    ;; current match during search."

    (define isearch-lazy-highlight-overlays (make-parameter '()))
    ;; ^ GNU Emacs's `isearch-lazy-highlight-overlays'.

    (define (isearch-highlight beg end)
      ;; GNU Emacs's `isearch-highlight': "Highlight the current match."
      ;; "1001 is higher than lazy's 1000 and ediff's 100+" - the C's own
      ;; note, and the reason the current match wins where a lazy overlay
      ;; covers the same characters. An overlay that already exists is
      ;; *moved* rather than replaced, which is what the C does and keeps
      ;; one overlay alive across a search instead of one per keystroke.
      ;;--------------------------------------------------------------
      (when (*search-highlight*)
        (if (isearch-overlay)
            (move-overlay (isearch-overlay) beg end (current-buffer))
            (let ((overlay (make-overlay beg end)))
              (isearch-overlay overlay)
              (overlay-put overlay 'priority 1001)
              (overlay-put overlay 'face 'isearch)))))

    (define (isearch-dehighlight)
      ;; GNU Emacs's `isearch-dehighlight': "Cancel the current-match
      ;; highlighting."
      ;;--------------------------------------------------------------
      (when (isearch-overlay)
        (delete-overlay (isearch-overlay))
        (isearch-overlay #f)))

    (define (lazy-highlight-cleanup force)
      ;; GNU Emacs's `lazy-highlight-cleanup': "Stop lazy highlighting and
      ;; remove extra highlighting from current buffer. FORCE non-nil means
      ;; do it whether or not `lazy-highlight-cleanup' is nil." The C's
      ;; second argument PROCRASTINATE is its idle-timer bookkeeping and
      ;; has nothing to postpone here - the loop is run when it is asked
      ;; for, not on a timer.
      ;;--------------------------------------------------------------
      (when (or force (*lazy-highlight-cleanup*))
        (for-each delete-overlay (isearch-lazy-highlight-overlays))
        (isearch-lazy-highlight-overlays '())))

    (define (isearch-lazy-highlight-match beg end)
      ;; GNU Emacs's `isearch-lazy-highlight-match`: one overlay per other
      ;; match. "1000 is higher than ediff's 100+, but lower than isearch
      ;; main overlay's 1001" - the C's note again.
      ;;--------------------------------------------------------------
      (let ((overlay (make-overlay beg end)))
        (isearch-lazy-highlight-overlays
         (cons overlay (isearch-lazy-highlight-overlays)))
        (overlay-put overlay 'priority 1000)
        (overlay-put overlay 'face 'lazy-highlight)
        overlay))

    (define (isearch-lazy-highlight-search text regexp from case-fold?)
      ;; GNU Emacs's `isearch-lazy-highlight-search': "Search ahead for the
      ;; next or previous match, for lazy highlighting. Attempt to do the
      ;; search exactly the way the pending Isearch would."
      ;;
      ;; The C searches the *buffer*, with the same search function the
      ;; search itself uses, so a regexp search highlights regexp matches.
      ;; Here the caller has already copied out the window - one copy for
      ;; the whole pass, see `isearch-lazy-highlight-update' - and this
      ;; searches that with `string-match`, the same regexp engine over a
      ;; string (`search.c:442`). REGEXP is the pattern the search itself
      ;; would use, built by `isearch-search-regexp` or, on the
      ;; minibuffer's path, quoted/not by its REGEXP argument. Searching
      ;; the window's text rather than one row's is what lets a match
      ;; spanning a line break be highlighted.
      ;;
      ;; The answer is the match's start index in TEXT, or #f; the match
      ;; data it leaves is TEXT's, zero-based.
      ;;--------------------------------------------------------------
      (parameterize ((*case-fold-search* case-fold?))
        (string-match regexp text from)))

    (define (isearch-lazy-highlight-update ed window pattern case-fold?
                                           search-regexp)
      ;; GNU Emacs's `isearch-lazy-highlight-update': every match of the
      ;; search string in the window is highlighted.
      ;;
      ;; The C walks outwards from the match point is on and wraps at the
      ;; window's edges, so that the matches nearest point are made first
      ;; when `lazy-highlight-max-at-a-time' cuts a pass short; the set it
      ;; arrives at is the window's matches, and that is the set made here
      ;; in one pass. Emacs defers the work to an idle timer so that a
      ;; long search stays responsive; here it is one screenful, so it is
      ;; done where the C's loop would eventually get to.
      ;;
      ;; The window is copied out **once** and the pass walks the copy.
      ;; Searching the buffer a match at a time would be quadratic and was:
      ;; the engine's `text-editor-search-forward' copies from its start
      ;; argument to the end of the *buffer* on every call, and
      ;; `make-buffer-string' reads character by character through the
      ;; engine, so a per-match copy of a two-kilobyte window cost about a
      ;; millisecond for each of a screenful of matches - 165ms per
      ;; keystroke on an 800KB file, which is what "isearch has become
      ;; super slow" was. One copy for the pass is the whole of it.
      ;;--------------------------------------------------------------
      (save-match-data
        (lazy-highlight-cleanup #t)
        (when (and (*isearch-lazy-highlight*)
                   (< 0 (string-length pattern))
                   (eq? (window-buffer window) ed))
          (let* ((limit (min (window-end window) (buffer-z ed)))
                 (start (min (window-start window) limit))
                 (text (make-buffer-string ed start limit))
                 (end (string-length text)))
            (let loop ((at 0))
              (let ((found (isearch-lazy-highlight-search
                            text search-regexp at case-fold?)))
                ;; a match running past the end of the window is not one of
                ;; the window's matches, which is what a bounded search means
                (if (not found)
                    #f
                    (let ((mbeg (match-beginning 0))
                          (mend (match-end 0)))
                      (when (<= mend end)
                        (when ((isearch-filter-predicate) (+ start mbeg)
                                                          (+ start mend))
                          (isearch-lazy-highlight-match (+ start mbeg)
                                                        (+ start mend)))
                        ;; an empty match must not make the pass loop on one
                        ;; position (Emacs advances past it the same way)
                        (loop (if (= mbeg mend) (+ mend 1) mend)))))))))))

    (define (isearch-no-upper-case-p string regexp-flag)
      ;; GNU Emacs's `isearch-no-upper-case-p' (isearch.el:3945):
      ;; "Return t if there are no upper case chars in STRING. If
      ;; REGEXP-FLAG is non-nil, disregard letters preceded by `\\'
      ;; (but not `\\\\') since they have special meaning in a regexp."
      ;; The upper-case test is the C's own: a character that
      ;; downcases to something else has upper case; one that does
      ;; not - a digit, a punctuation mark - has not.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (quote-flag #f) (found #f))
        (cond
         (found #f)
         ((>= i (string-length string)) #t)
         ((and regexp-flag (char=? (string-ref string i) #\\))
          (loop (+ i 1) (not quote-flag) #f))
         (else
          (loop (+ i 1) #f
                (and (not quote-flag)
                     (not (char=? (string-ref string i)
                                  (char-downcase
                                   (string-ref string i))))))))))

    (define (isearch-printing-char key)
      ;; The character the key *event* KEY is, or #f when it prints
      ;; nothing - a function key, an arrow, a `M-` key.
      ;;
      ;; A plain character key is itself, which the event spells as its
      ;; own code. TAB and `C-j` are control keys - the decoders fold
      ;; them to control-I and control-J, which are the events 9 and 10 -
      ;; and GNU Emacs's `isearch-printing-char' takes both, so
      ;; a search can be given a tab or a line break to find: that is how
      ;; `C-s foo C-j bar` searches for a string with a line break in
      ;; it.
      ;;
      ;; It compares the *event* rather than a character code, because
      ;; a code above 127 is ambiguous: it is a `M-` key's `CHAR_META`
      ;; form, which the search must *not* take for a character, and it
      ;; is also an ordinary accented letter, which it must. What tells
      ;; them apart is the modifier bits: `(kbd "M-a")' is `a' plus
      ;; `CHAR_META', and the plain character is below every one of
      ;; them - `char-alt' being the lowest of the six. A named key
      ;; (`up', `f1') is a symbol and is not a character at all.
      ;;--------------------------------------------------------------
      (cond
       ((not (integer? key)) #f)
       ((= key 9) #\tab)
       ((= key 10) #\newline)
       ((and (< key char-alt) (>= key 32)) (integer->char key))
       (else #f)))

    (define (isearch-done-ring! pattern)
      ;; The tail of GNU Emacs's `isearch-done` (`isearch.el:1531`):
      ;;
      ;;   (if (and (> (length isearch-string) 0) (not nopush))
      ;;       (isearch-update-ring isearch-string isearch-regexp))
      ;;
      ;; **The exits that pass NOPUSH** are `isearch-cancel` - C-g on a
      ;; successful search, which goes back to where the search started -
      ;; and `isearch-edit-string`. None of the normal exits is either,
      ;; so each of them records what it searched for.
      ;;--------------------------------------------------------------
      (when (< 0 (string-length pattern))
        (isearch-update-ring pattern isearch-regexp)))

    ;;----------------------------------------------------------------
    ;; The search's tool bar - `isearch.el:800-855`, `:1309`, `:1507`
    ;;
    ;; **Emacs replaces the whole tool bar for the duration of a
    ;; search**: `isearch-mode` sets the buffer-local `tool-bar-map` to
    ;; `isearch-tool-bar-map`, and `isearch-done` puts the buffer's own
    ;; map back. Here `tool-bar-map` is a buffer-local slot keyed by
    ;; that symbol, which `tool-bar.scm`'s `%tool-bar-map` reads - so
    ;; the swap is the same three lines Emacs writes, and `force-mode-
    ;; line-update` is what makes the bar rebuild them.
    ;;
    ;; One of Emacs's eight items is not carried: "Show hits" is
    ;; `isearch-occur`, which needs `occur` (replace.el's second half,
    ;; ~1500 lines), and `occur` is not ported. Its icon ships with the
    ;; others for when it comes.
    ;;
    ;; **`:visible` on "Finish" is Emacs's own form**, evaluated when the
    ;; bar is built: the button exists only once something has been
    ;; typed, which is why Undo is the fourth button at rest. It reads
    ;; the module-level `isearch-string`, which the loop publishes every
    ;; iteration and `force-mode-line-update` makes the bar re-evaluate.
    ;;
    ;; The `:filter` on "Abort" (choose `isearch-abort` or
    ;; `isearch-cancel` by whether the search succeeds) is *not* carried:
    ;; the filter runs in `menu-item-eval-property`, whose evaluation
    ;; module is the ambient one and not this library, so it cannot read
    ;; `isearch-success` except through an exported variable - and its
    ;; two answers are the two halves of the C-g branch, which the search
    ;; already picks between, so the button is always "Abort" and does
    ;; what C-g does.
    ;;----------------------------------------------------------------

    (define isearch-tool-bar-old-map #f)
    ;; ^ GNU Emacs's `isearch-tool-bar-old-map` (`isearch.el:800'):
    ;; "Variable holding the old local value of `tool-bar-map', if any."
    ;; A plain variable: Emacs only reads and `setq`s it.
    (set! isearch-tool-bar-old-map isearch-tool-bar-old-map)

    ;;----------------------------------------------------------------
    ;; The search's state, as Emacs's globals
    ;;
    ;; GNU Emacs keeps the running search in `defvar`s - `isearch-string`
    ;; and the rest - because things outside the search's own code read
    ;; them while it is running: the tool bar's `:visible` form, and
    ;; `isearch-query-replace`. The loop below keeps its state in `loop`
    ;; bindings, so each iteration publishes it here, at the point
    ;; Emacs's `isearch-update` would have left it.
    ;;
    ;; They are plain variables, not parameters: Emacs `defvar`s them and
    ;; sets them with `setq` (this tree's `set!`), and the one place a
    ;; `let` binds one of them apart (`isearchb`) is not ported.
    ;;--------------------------------------------------------------

    (define isearch-string "")
    ;; ^ GNU Emacs's `isearch-string` (`isearch.el:860`): the search
    ;; string being typed. The Finish button's `:visible` form reads it.
    (define isearch-success #t)
    ;; ^ `isearch-success` (`:861`): whether the last search matched.
    ;; GNU Emacs's `isearch-forward` variable (`:860`) is *not* carried:
    ;; it shares its name with the command C-s runs, which a Lisp-1 keeps
    ;; in one place, and nothing in `isearch-query-replace` reads the
    ;; direction - its BACKWARD comes from the prefix argument.
    (define isearch-case-fold-search #f)
    ;; ^ `isearch-case-fold-search' (`isearch.el:931'): the current
    ;; folding. Emacs's `defvar` default is **nil** - a search sets it as
    ;; it runs (`search-upper-case`'s rules), and a command that records
    ;; a search *outside* an isearch - the menu's nonincremental searches
    ;; - records this nil. It was #t here, which only differed on that
    ;; path: the ring string would say the search folded when Emacs's
    ;; says it did not, and `C-s C-s` would then fold differently from
    ;; Emacs.
    (define isearch-other-end #f)
    ;; ^ `isearch-other-end' (`:863`): "The end of the last match
    ;; opposite to point" - so that `isearch-query-replace` can put point
    ;; at the beginning of what matched.
    (define isearch-regexp #f)
    ;; ^ `isearch-regexp` (`:866`): whether the search string is a
    ;; regexp. `isearch-toggle-regexp` (M-r) flips it, and
    ;; `isearch-search-regexp` is the one reader that chooses a pattern
    ;; with it.
    (define isearch-regexp-function #f)
    ;; ^ `isearch-regexp-function` (`:867`): nil for a plain search, or
    ;; the function that rewrites the string into a regexp -
    ;; `word-search-regexp` (M-s w) and `isearch-symbol-regexp` (M-s _)
    ;; here. Emacs can also hold the symbol `t` for "words"; the toggles
    ;; store the procedure itself, and `isearch--describe-regexp-mode`
    ;; accepts both spellings.
    (define isearch-barrier #f)
    ;; ^ `isearch-barrier` (`:868`): "Position of the start of the
    ;; current search, for Regexp" - set by `isearch-repeat`, and the
    ;; bound the backward extension in `isearch-search-and-update`
    ;; must not pass.
    (define isearch-opoint #f)
    ;; ^ `isearch-opoint` (`:846`): where the search started. The
    ;; command keeps its own local of the same name; this is the one the
    ;; search functions read (Emacs has only the global).
    (define isearch-adjusted #f)
    ;; ^ `isearch-adjusted` (`:869`): `lax' while a word search's end is
    ;; allowed to be mid-word, `toggle' just after a mode toggle. When it
    ;; is non-nil the retry from the previous match's other end is
    ;; suppressed, which is what `isearch-search-and-update` tests.
    (define isearch-just-started #f)
    ;; ^ `isearch-just-started` (`isearch.el:app`): set when a search
    ;; starts and cleared by `isearch-search`; a repeat at the very first
    ;; empty match does not advance past it.
    (define isearch-match-start #f)
    (define isearch-match-end #f)
    ;; ^ The last successful search's bounds. Emacs keeps this in
    ;; `isearch-match-data` (`isearch.el:864`); the renderer here wants
    ;; the two positions, and a failed search leaves them alone as
    ;; Emacs's match data is left alone.
    (set! isearch-string isearch-string)
    (set! isearch-success isearch-success)
    (set! isearch-case-fold-search isearch-case-fold-search)
    (set! isearch-other-end isearch-other-end)
    (set! isearch-regexp isearch-regexp)
    (set! isearch-regexp-function isearch-regexp-function)
    (set! isearch-barrier isearch-barrier)
    (set! isearch-opoint isearch-opoint)
    (set! isearch-adjusted isearch-adjusted)
    (set! isearch-just-started isearch-just-started)
    (set! isearch-match-start isearch-match-start)
    (set! isearch-match-end isearch-match-end)

    (define (isearch-tool-bar-image image-name)
      ;; GNU Emacs's `isearch-tool-bar-image` (`isearch.el:803`):
      ;; "Return an image specification for IMAGE-NAME."
      ;;
      ;; Emacs's body is `(eval (tool-bar--image-expression
      ;; image-name))`. The helper is `(schemacs image)`'s here
      ;; (see the note there), and the one-argument `eval` runs in the
      ;; module evaluating the item's `:image` form - `tool-bar.scm`'s,
      ;; where `find-image` and the display predicates are imported,
      ;; just as Emacs's runs in the one obarray.
      ;;--------------------------------------------------------------
      (eval (tool-bar--image-expression image-name) (current-module)))

    (define isearch-tool-bar-map
      ;; GNU Emacs's `isearch-tool-bar-map` (`isearch.el:807`): the bar
      ;; a search shows. Defined in Emacs's order, minus the two items
      ;; the header names; a keymap here prepends, as Emacs's does, so
      ;; the bar reads the same way round.
      ;;--------------------------------------------------------------
      (let ((map (make-sparse-keymap)))
        (define-key map (vector 'isearch-describe-mode)
          (list 'menu-item "Help" 'isearch-describe-mode
                ':help "Get help for Isearch"
                ':image '(isearch-tool-bar-image "help")))
        (define-key map (vector 'isearch-occur)
          (list 'menu-item "Show hits" 'isearch-occur
                ':help "Show each search hit"
                ':image '(isearch-tool-bar-image "index")))
        (define-key map (vector 'isearch-query-replace)
          (list 'menu-item "Replace" 'isearch-query-replace
                ':help "Replace search string"
                ':image '(isearch-tool-bar-image "search-replace")))
        (define-key map (vector 'isearch-delete-char)
          (list 'menu-item "Undo" 'isearch-delete-char
                ':help "Undo last input item"
                ':image '(isearch-tool-bar-image "undo")))
        (define-key map (vector 'isearch-exit)
          (list 'menu-item "Finish" 'isearch-exit
                ':help "Finish search leaving point where it is"
                ':image '(isearch-tool-bar-image "exit")
                ;; Emacs's own `:visible` (`isearch.el:829`): the button
                ;; is there only once the search string has something in
                ;; it. `string-equal` is Emacs's and is in the user
                ;; environment the item is evaluated in.
                ':visible '(not (string-equal isearch-string ""))))
        (define-key map (vector 'isearch-cancel)
          (list 'menu-item "Abort" 'isearch-cancel
                ':help "Abort search"
                ':image '(isearch-tool-bar-image "close")))
        (define-key map (vector 'isearch-repeat-forward)
          (list 'menu-item "Repeat forward" 'isearch-repeat-forward
                ':help "Repeat search forward"
                ':image '(isearch-tool-bar-image "right-arrow")))
        (define-key map (vector 'isearch-repeat-backward)
          (list 'menu-item "Repeat backward" 'isearch-repeat-backward
                ':help "Repeat search backward"
                ':image '(isearch-tool-bar-image "left-arrow")))
        map))

    (define-command (isearch-describe-mode)
      ;; GNU Emacs's `isearch-describe-mode` (`isearch.el:544`):
      ;; "Display documentation of Isearch mode." Its body is
      ;; `(describe-function 'isearch-forward)` under
      ;; `isearch--display-help-action` (a display-buffer action
      ;; selecting the help window, not carried - the help buffer shows
      ;; the ordinary way), then `(when isearch-mode (isearch-update))`,
      ;; which the search loop's next key does here.
      ;;--------------------------------------------------------------
      "Display documentation of Isearch mode."
      (interactive)
      (describe-function isearch-forward))

    (define (isearch-done ed opoint frame nopush edit)
      ;; GNU Emacs's `isearch-done` (`isearch.el:1457`): "Exit Isearch
      ;; mode. Called by all commands that terminate isearch-mode. For
      ;; successful search, pass no args. For a failing search, NOPUSH is
      ;; t. For going to the minibuffer to edit the search string, NOPUSH
      ;; is t and EDIT is t. If NOPUSH is non-nil, we don't push the
      ;; string on the search ring."
      ;;
      ;; **The tool bar is the `dynamic-wind`'s, not this function's.**
      ;; Emacs restores the buffer's own `tool-bar-map` here; here the
      ;; wind around the whole search does it on every exit, which is the
      ;; same moment for every exit but this one - the search's exit runs
      ;; before the wind's after-thunk and both restore the same map, so
      ;; an extra restore here would have to know the wind is still to
      ;; come or it would kill the local the wind is about to restore.
      ;;
      ;; Not carried: `isearch-resume-in-command-history`, the hooks
      ;; (`pre-command-hook`, `isearch-mode-end-hook` and the rest - no
      ;; isearch-mode is installed as a command hook here), the window
      ;; configuration restore (`isearch-slow-terminal-mode` is nil),
      ;; the input method, the intangible-text step, and `edit`'s
      ;; `exit-recursive-edit` (the search is a loop, not a recursive
      ;; edit). EDIT itself is read: it is what suppresses the "Mark
      ;; saved" message, as `(> (minibuffer-depth) 0)` does.
      ;;--------------------------------------------------------------
      (unless nopush
        (isearch-done-ring! isearch-string))
      (*search-pattern* #f)
      (isearch-dehighlight)
      (lazy-highlight-cleanup #t)
      (set!frame-message frame "")
      ;; "If there was movement, mark the starting position. Maybe
      ;; should test difference between and set mark only if >
      ;; threshold."
      ;;
      ;; **Three departures stood here and are gone.** The mark was *set*
      ;; rather than pushed, so the mark that was already there went
      ;; nowhere instead of onto the ring; the `transient-mark-mode` +
      ;; `mark-active` arm was missing, so an already-active region was
      ;; moved and announced where Emacs leaves it alone and says
      ;; nothing; and the message did not ask whether a prompt is up -
      ;; which is what `(> (minibuffer-depth) 0)` is, here the echo area
      ;; being in use, or EDIT.
      ;;
      ;; **`(not (= ...))` and `begin`, not `(/= ...)` and `progn`.**
      ;; Neither of those is `(scheme base)`'s - they are Guile core
      ;; bindings, and a library here imports only what it names.
      (if (not (= (buffer-pt ed) opoint))
          (or (and (transient-mark-mode-value) (mark-active))
              (begin
                (push-mark opoint #t)
                (or edit (*echo-area-buffer*)
                    (set!frame-message
                     frame "Mark saved where search started"))))))

    (define (isearch forward? regexp? regexp-function)
      ;; The incremental search itself: read a key, act on it, search
      ;; again, and keep going until a key ends the search. Returns
      ;; nothing; point and the mark are left as the search left them.
      ;;
      ;; REGEXP? and REGEXP-FUNCTION are GNU Emacs's `isearch-regexp' and
      ;; `isearch-regexp-function' as `isearch-mode` receives them: a
      ;; regexp search (C-M-s), a word search (M-s w, the function
      ;; `word-search-regexp`) or a symbol search (M-s _, the function
      ;; `isearch-symbol-regexp`). `search-default-mode` is folded in here
      ;; exactly as `isearch-mode` does (`isearch.el:1262`).
      ;;--------------------------------------------------------------
      (let* ((frame (*current-frame*))
             (ed (current-editor))
             ;; the window whose matches are highlighted lazily, which is
             ;; the one the search is being watched in
             (window (frame-selected-window frame))
             (opoint (buffer-pt ed)))
        ;; `isearch-regexp (or regexp (and (not regexp-function) (eq
        ;; search-default-mode t)))` and
        ;; `isearch-regexp-function (or regexp-function (and (functionp
        ;; search-default-mode) (not regexp) search-default-mode))`.
        (let* ((default (search-default-mode))
               (regexp? (or regexp?
                            (and (not regexp-function)
                                 (eq? default #t)))))
          (set! isearch-regexp-function
                (or regexp-function
                    (and (procedure? default)
                         (not regexp?)
                         default)))
          (set! isearch-regexp regexp?))
        (set! isearch-adjusted #f)
        (set! isearch-opoint opoint)
        (set! isearch-barrier opoint)
        ;; `isearch-mode`'s init sets it nil (`isearch.el:1293`); without
        ;; it the first typed character would "back up" to a match the
        ;; *previous* search left behind.
        (set! isearch-other-end #f)
        (set! isearch-just-started #t)
        (set! isearch-match-start #f)
        (set! isearch-match-end #f)
        ;; GNU Emacs's `isearch-mode` (`isearch.el:1309`): "If a local
        ;; value of `tool-bar-map` exists, save it, then set the
        ;; buffer-local value to the isearch map." The swap is a
        ;; buffer-local slot keyed by the symbol, which `tool-bar.scm`'s
        ;; `%tool-bar-map` reads; `force-mode-line-update` is what makes
        ;; the bar rebuild with the search's own items.
        (when (local-variable-p 'tool-bar-map ed)
          (set! isearch-tool-bar-old-map
                (buffer-local-value ed 'tool-bar-map)))
        (set-buffer-local-value! ed 'tool-bar-map isearch-tool-bar-map)
        (force-mode-line-update)
        ;; **The restore is a `dynamic-wind`** - Emacs's `unwind-protect`
        ;; around a read that can raise a quit - so every way out of the
        ;; search puts the buffer's own bar back.
        ;; The wind's answer is the loop's: normally nothing, but the
        ;; Replace button's branch answers a thunk, and a command that
        ;; runs `perform-replace` must not do it inside this wind.
        (let ((after
               (dynamic-wind
                (lambda () #t)
                (lambda ()
        ;; Emacs's `isearch-mode` starts a search with the ring's yank
        ;; pointer cleared (`isearch.el:1292`), so `C-s C-s` begins at the
        ;; ring's car however the last search was walked, and with no
        ;; error outstanding.
        (set! search-ring-yank-pointer #f)
        (set! isearch-error #f)
        (let loop ((pattern "")
                   (direction (if forward? 'forward 'backward))
                   (states '())
                   (success? #t)
                   (wrapped? #f)
                   ;; "isearch-case-fold-search case-fold-search" - the
                   ;; buffer's own starting value, as `isearch-mode` sets.
                   ;; From there an upper-case letter typed into the
                   ;; search turns folding off (`search-upper-case`).
                   (case-fold? (*case-fold-search*))
                   ;; whether to draw before waiting for the next key
                   (redraw? #t))
          (*search-pattern* (and (< 0 (string-length pattern)) pattern))
          (*search-case-fold?* case-fold?)
          ;; Publish the state Emacs keeps in globals (`isearch-string`
          ;; and the rest): the tool bar's `:visible` form reads it when
          ;; the bar is built, and `isearch-query-replace` reads all of
          ;; it when the Replace button runs. At this point in the
          ;; iteration it is what Emacs's `isearch-update` has just
          ;; left.
          (set! isearch-string pattern)
          (set! isearch-success success?)
          (set! isearch-case-fold-search case-fold?)
          ;; and record what was found as overlays for the display to
          ;; draw - the match point is on with the `isearch' face, the
          ;; others in the window with `lazy-highlight'. This is GNU
          ;; Emacs's `isearch-search' followed by
          ;; `isearch-lazy-highlight-new-loop', run on the key rather than
          ;; on an idle timer, there being no timer to hang it on and only
          ;; a screenful of work to do.
          (if (and success? isearch-match-start isearch-match-end)
              (begin
                ;; "The end of the last match opposite to point"
                ;; (`isearch-other-end'): the match's beginning when the
                ;; search goes forward, its end when it goes back - set by
                ;; the search itself, and republished here for the tool
                ;; bar and `isearch-query-replace`.
                (set! isearch-other-end
                      (if (eq? direction 'forward)
                          isearch-match-start
                          isearch-match-end))
                (isearch-highlight isearch-match-start isearch-match-end))
              ;; a failing search leaves the last highlight where it was,
              ;; as `isearch-search' leaves the overlay alone when it
              ;; finds nothing
              #f)
          (isearch-lazy-highlight-update
           ed window pattern case-fold?
           (isearch-search-regexp pattern #f))
          ;; `isearch-update` ends with `(setq isearch-adjusted nil
          ;; isearch-yank-flag nil)` (`isearch.el:1449`): the "pending"
          ;; state lasts one command only, so the *next* typed character
          ;; retries from the previous match's other end again. Without
          ;; this a mode toggled with M-r would suppress the retry for
          ;; the rest of the search, and a regexp typed after the toggle
          ;; could never grow past its first character.
          (set! isearch-adjusted #f)
          (set!frame-message
           frame
           (isearch-message pattern direction success? wrapped? case-fold?
                            (buffer-pt ed) opoint))
          ;; `isearch-update` ends with `(force-mode-line-update)`, which
          ;; is what makes the tool bar re-read `isearch-string`: the
          ;; Finish button appears with the first character typed and
          ;; goes when the last one is deleted. **It is safe per key
          ;; only because that function sets `update_mode_lines` and not
          ;; `windows_or_buffers_changed`** - the C's split; with the
          ;; strong flag the search's own highlight went with the
          ;; garbaged frame (`pty isearch-multiline`).
          (force-mode-line-update)
          ;; Draw only when there is something new to draw. The read is
          ;; *timed* whenever the development REPL is open - `read-wait-ms',
          ;; for the reason its note gives - so most iterations of this loop
          ;; are a read that found nothing, and drawing on those repaints
          ;; the whole terminal ten times a second for a search that has not
          ;; moved. GNU Emacs draws from `isearch-update', which the *state*
          ;; changes call, not from a read that timed out; same rule.
          (when redraw? (render! frame))
          ;; The key as `read-key-event' answers it: the *key event* GNU
          ;; Emacs's `read_char' would have answered with, with the
          ;; display's own form already normalised away at the read.
          ;; Nothing below this line knows which front end is running,
          ;; which is the whole point - a comparison against a character
          ;; was a terminal-shaped test, and on Gtk every key is an
          ;; integer, so a search there matched none of them and no key
          ;; did anything, `RET' and `C-g' included.
          ;;
          ;; The exits below compare the event itself: 13 is RET, 7 is
          ;; `C-g', 19 is `C-s', and that is what Emacs's
          ;; `isearch-mode-map' binds them as - `(kbd "RET")' and the
          ;; rest are those same integers. A key that is not a character
          ;; - `M-<', an arrow, a resize - is a symbol or carries
          ;; modifiers, and takes neither an exit nor a printing
          ;; character.
          (let* ((key (isearch-read-key))
                 ;; **A tool bar click is two events** - `tool-bar` and
                 ;; the item's key - the pair the command loop's modal
                 ;; lookup walks and this loop has no lookup for. The
                 ;; item's key is the command name the bar defined it
                 ;; with (`pgtk-tool-bar-selection!` queues both).
                 (key (if (eq? key 'tool-bar) (isearch-read-key) key))
                 ;; The bar's keys answer the same things the search's
                 ;; own keys do: repeat forward is C-s, repeat backward
                 ;; C-r, finish RET, abort C-g (Emacs's `isearch-abort`,
                 ;; which is what C-g is bound to), undo DEL. `Abort`'s
                 ;; Emacs `:filter` would pick `isearch-cancel` on a
                 ;; successful search; its effect is this same C-g
                 ;; branch's successful arm, so one code serves both.
                 (code (cond ((integer? key) key)
                             ((eq? key 'isearch-repeat-forward) 19)
                             ((eq? key 'isearch-repeat-backward) 18)
                             ((eq? key 'isearch-exit) 13)
                             ((eq? key 'isearch-cancel) 7)
                             ((eq? key 'isearch-delete-char) 127)
                             (else #f)))
                 (printable (and key (isearch-printing-char key))))
            (cond
             ;; The Help button is a real command rather than a search
             ;; action: it shows the documentation and the search goes
             ;; on (`isearch-describe-mode`'s own body).
             ((eq? key 'isearch-describe-mode)
              (isearch-describe-mode)
              (loop pattern direction states success? wrapped? case-fold? #t))
             ;; The Replace button runs `isearch-query-replace`, which is
             ;; a command of replace.el's and has to run *outside* the
             ;; search: it reads the TO string in the minibuffer and then
             ;; runs `perform-replace`'s own prompt loop, and the
             ;; buffer's tool bar must be back before either. So this
             ;; branch exits the search - the command's own first act is
             ;; `(isearch-done nil t)` - and answers a thunk that
             ;; `isearch` runs once the wind has restored the bar.
             ((eq? key 'isearch-query-replace)
              (isearch-done ed opoint frame #f #t)
              (lambda () (call-interactively 'isearch-query-replace)))
             ;; The Show hits button runs `isearch-occur`, a command of
             ;; replace.el's (placed there for the import graph's reason
             ;; `isearch-query-replace` is). **The search does not exit
             ;; first**: Emacs 31.1's command tests a symbol property
             ;; (`isearch-exit`) that nothing ever puts on it -
             ;; `emacs -Q --batch` answers nil - so `occur` displays its
             ;; buffer with the search still running, and the next key
             ;; continues the search. This loop does the same.
             ((eq? key 'isearch-occur)
              (call-interactively 'isearch-occur)
              (loop pattern direction states success? wrapped? case-fold? #t))
             ;; ---- the search-mode toggles ----
             ;; `isearch-toggle-regexp` is M-r, and `isearch-toggle-case-fold`
             ;; is M-c (`isearch.el:606`, `:641`); the `M-s` prefix
             ;; (`isearch.el:642`) carries `w`, `_`, `r` and `c` for the
             ;; four toggles. **Compared as key *events***: `(kbd "M-r")`
             ;; is a one-event vector, so the event is its element - the
             ;; mistake `M-p` made for months (see the ring branch above).
             ((eqv? key (vector-ref (kbd "M-r") 0))
              (isearch-toggle-regexp)
              (loop pattern direction states isearch-success #f
                    isearch-case-fold-search #t))
             ((eqv? key (vector-ref (kbd "M-c") 0))
              (isearch-toggle-case-fold)
              (loop pattern direction states isearch-success #f
                    isearch-case-fold-search #t))
             ((eqv? key (vector-ref (kbd "M-s") 0))
              (let* ((next (isearch-read-key))
                     (w (vector-ref (kbd "M-s w") 1))
                     (under (vector-ref (kbd "M-s _") 1))
                     (r (vector-ref (kbd "M-s r") 1))
                     (c (vector-ref (kbd "M-s c") 1)))
                (cond ((eqv? next w) (isearch-toggle-word))
                      ((eqv? next under) (isearch-toggle-symbol))
                      ((eqv? next r) (isearch-toggle-regexp))
                      ((eqv? next c) (isearch-toggle-case-fold))
                      (else #f))
                (loop pattern direction states isearch-success #f
                      isearch-case-fold-search #t)))
             ;; ---- keys that end the search ----
             ((eqv? code 13)                                 ; isearch-exit
              (isearch-done ed opoint frame #f #f))
             ;; isearch-abort: give up the search if it found something,
             ;; otherwise take back what was typed until it finds again
             ((eqv? code 7)
              (if success?
                  ;; `isearch-cancel` (`isearch.el:1770`): `(goto-char
                  ;; isearch-opoint) (isearch-done t t)` and then the
                  ;; quit the command loop reports as "Quit" - which is
                  ;; the echo-area message here, since the search is not
                  ;; a recursive edit to signal out of.
                  (begin
                    (set-point ed opoint)
                    (isearch-done ed opoint frame #t #t)
                    (set!frame-message frame "Quit"))
                  (let ((popped (isearch-pop-to-success ed states)))
                    (loop (car popped) direction (cdr popped) #t #f
                          case-fold? #t))))
             ;; ---- keys that move the search on ----
             ((eqv? code 19)                                 ; C-s
              (let ((next (isearch-repeat ed states pattern direction
                                          case-fold? success? wrapped?
                                          'forward)))
                (loop (car next) 'forward (cadr next) (caddr next)
                      (cadddr next) (list-ref next 4) #t)))
             ((eqv? code 18)                                 ; C-r
              (let ((next (isearch-repeat ed states pattern direction
                                          case-fold? success? wrapped?
                                          'backward)))
                (loop (car next) 'backward (cadr next) (caddr next)
                      (cadddr next) (list-ref next 4) #t)))
             ;; isearch-ring-advance / isearch-ring-retreat, `M-n` and
             ;; `M-p` (`isearch.el:639-640`): walk the search ring.
             ;;
             ;; **A departure, named.** Emacs's `isearch-ring-adjust`
             ;; runs the search only when `search-ring-update` is non-nil
             ;; and otherwise goes to `isearch-edit-string`, which puts
             ;; the string into the minibuffer for editing. There is no
             ;; isearch minibuffer edit here, so the ring always searches
             ;; - the `search-ring-update` branch - and that variable is
             ;; not carried.
             ;; **`(kbd "M-n")` is a *sequence* - a vector of events**,
             ;; as every `kbd` answer is here, because `define-key` takes
             ;; one. Comparing the key event with the vector was false
             ;; for ever, so this branch never ran; the event is the
             ;; vector's first element.
             ((memv key (list (vector-ref (kbd "M-n") 0)
                              (vector-ref (kbd "M-p") 0)))
              (let ((entry (isearch-ring-adjust1
                            (eqv? key (vector-ref (kbd "M-n") 0)))))
                (if (not entry)
                    (begin
                      (set! isearch-error "No previous search string")
                      (loop pattern direction states success? wrapped?
                            case-fold? #t))
                    (let* ((string (car entry))
                           (fold? (if (cdr entry) (cdr entry) case-fold?))
                           (found (isearch-search-from-point!
                                   ed string direction fold?)))
                      (set! isearch-error #f)
                      (loop string direction
                            (cons (list pattern (buffer-pt ed) success?)
                                  states)
                            found #f fold? #t)))))
             ;; isearch-delete-char, which GNU Emacs binds to `"\177"'
             ;; (`isearch.el:607') - DEL is 127, its own key. `C-h' is
             ;; unbound in `isearch-mode-map' there (`isearch.el:608'
             ;; makes `[backspace]' explicitly undefined too), so it
             ;; falls through to the give-the-key-back branch below.
             ((eqv? code 127)
              (set! isearch-error #f)
              (if (null? states)
                  (loop pattern direction states success? wrapped?
                        case-fold? #t)
                  (let ((popped (isearch-pop-state ed states)))
                    (loop (car popped) direction (cdr popped) #t #f
                          case-fold? #t))))
             ;; ---- keys that add to the search string ----
             ((eqv? code 23)                                 ; C-w
              ;; isearch-yank-word-or-char: the word (or character) at
              ;; point joins the search string
              (set! isearch-error #f)
              (let ((new (string-append pattern (isearch-word-at-point ed))))
                (loop new direction
                      (cons (list pattern (buffer-pt ed) success?)
                            states)
                      (isearch-search! ed new direction case-fold?)
                      #f isearch-case-fold-search #t)))
             ((eqv? code 25)                                 ; C-y
              ;; `isearch-yank-kill`: "the latest kill joins the search
              ;; string" - Emacs's `(isearch-yank-string (current-kill 0))',
              ;; which also moves the ring's yank pointer.
              (set! isearch-error #f)
              (let ((new (string-append pattern (current-kill 0))))
                (loop new direction
                      (cons (list pattern (buffer-pt ed) success?)
                            states)
                      (isearch-search! ed new direction case-fold?)
                      #f isearch-case-fold-search #t)))
             ;; isearch-printing-char: the character joins the search
             ;; string. C-j and TAB count as characters to search for, as
             ;; they do in Emacs's isearch keymap - `isearch-printing-char'
             ;; takes them, and both are control keys in every decoder here.
             (printable
              (set! isearch-error #f)
              (let* ((new (string-append pattern (string printable)))
                     ;; Emacs's `search-upper-case': an upper-case letter
                     ;; TYPED into the search string turns case folding off;
                     ;; one yanked with C-w or C-y does not.
                     (fold? (and case-fold?
                                 (not (char-upper-case? printable)))))
                (loop new direction
                      (cons (list pattern (buffer-pt ed) success?)
                            states)
                      (isearch-search! ed new direction fold?)
                      #f isearch-case-fold-search #t)))
             ;; a control key the search does not use ends it and gives the
             ;; key back to the command loop: GNU Emacs's
             ;; `isearch-other-control-char' exits the search
             ;; (`isearch-exit') and re-executes the key, so `C-s C-s C-x
             ;; C-c' quits the editor instead of eating the `C-x' and
             ;; leaving `C-c' as an undefined key. The mark is left alone,
             ;; as it is on this exit.
             ((and code (< code 32))
              (isearch-done ed opoint frame #f #f)
              ;; Give the key back to the command loop to run, which is
              ;; what pushes it onto `unread-command-events' - Emacs's
              ;; `isearch-other-control-char' does the same, the loop's
              ;; read answering a pushed-back key before the display's.
              ;; The *event* is given back - the one form the command
              ;; loop's own read answers with and the one
              ;; `dispatch-input-event' takes.
              (*unread-command-events* (cons key (*unread-command-events*))))
             ;; anything else that is a *key* is not an answer to the
             ;; search, and ends it: a meta key such as `M-<', a function
             ;; key, an arrow. The key is given back to the command loop to
             ;; run, which is GNU Emacs's `isearch-other-meta-char' - and it
             ;; is what makes `M-<' leave the search and run
             ;; `beginning-of-buffer'. Without this a search simply ignored
             ;; the key: a terminal's `M-<' is the two bytes ESC and `<', so
             ;; the ESC took the control-key exit above, but a window system
             ;; sends ONE event with the meta modifier set, and that key
             ;; matched nothing and was thrown away.
             ;;
             ;; A read that answered nothing - a timeout, the end of input -
             ;; is `#f', which is not a key and is not given back; the
             ;; search simply reads again.
             (else
              (if key
                  (begin
                    (isearch-done ed opoint frame #f #f)
                    (*unread-command-events*
                     (cons key (*unread-command-events*))))
                  (loop pattern direction states success? wrapped?
                        case-fold? #f)))))))
         (lambda ()
           ;; GNU Emacs's `isearch-done` (`isearch.el:1507`): if the
           ;; buffer had its own `tool-bar-map`, put it back; otherwise
           ;; remove the local binding the search made.
           (with-current-buffer ed
             (if isearch-tool-bar-old-map
                 (begin (set-buffer-local-value! ed 'tool-bar-map
                                                 isearch-tool-bar-old-map)
                        (set! isearch-tool-bar-old-map #f))
                 (kill-local-variable 'tool-bar-map)))
           (force-mode-line-update)))))
          (when (procedure? after) (after)))))

    (define (isearch-pop-state ed states)
      ;; Take back the last state the search pushed, as DEL does.
      ;; Returns (pattern . states-left), with point put back where that
      ;; state was. A state is (pattern point success?).
      ;;--------------------------------------------------------------
      (if (null? states)
          (cons "" '())
          (let ((state (car states)))
            (set-point ed (cadr state))
            (cons (car state) (cdr states)))))

    (define (isearch-pop-to-success ed states)
      ;; Take back states until the search was succeeding again, which is
      ;; what C-g does while a search is failing (GNU Emacs's
      ;; `isearch-abort': "rub out until it is once more successful").
      ;; Returns (pattern . states-left).
      ;;--------------------------------------------------------------
      (let loop ((states states))
        (let ((popped (isearch-pop-state ed states)))
          (if (or (null? (cdr popped)) (caddr (car states)))
              popped
              (loop (cdr popped))))))

    (define (isearch-repeat ed states pattern direction case-fold?
                            success? wrapped? new-direction)
      ;; A repeated search: C-s or C-r while searching. Turning the search
      ;; around just searches the other way from where point is; the same
      ;; direction again moves on to the next match, and when there is
      ;; none the search fails - and only the repeat AFTER that one wraps
      ;; to the far end of the buffer (Emacs's `isearch-wrap-pause' is t:
      ;; pause first, then wrap).
      ;;
      ;; **A repeat with an empty search string searches the ring's car**,
      ;; which is how `C-s C-s` searches for the last search's string -
      ;; GNU Emacs's `isearch-repeat' (`isearch.el:1953'): "If search
      ;; string is empty, use last one." It happens only when the
      ;; direction does not change: a C-s that turns a backward search
      ;; around just turns it.
      ;;
      ;; The rest is the C's order: a direction change goes to the other
      ;; end of the match (so a C-r after a forward match searches back
      ;; from the match's start, not from its end), then the barrier is
      ;; set - "For subsequent \\| if regexp" - and then either the
      ;; empty-string answer, the wrap to the buffer's edge after a
      ;; failed repeat, the one-character advance past an empty match, or
      ;; the search from point. Point is moved by the search itself;
      ;; `isearch-search-from-point` answers only whether it found one.
      ;;
      ;; Returns (pattern states success? wrapped? case-fold?) - the
      ;; folding comes back because a ring string carries the folding it
      ;; was searched with.
      ;;--------------------------------------------------------------
      (let* ((turning? (not (eq? direction new-direction)))
             (forward? (eq? new-direction 'forward))
             (here (buffer-pt ed)))
        (set! isearch-string pattern)
        (set! isearch-case-fold-search case-fold?)
        (cond
         ((and (not turning?) (equal? pattern ""))
          (let ((entry (isearch-ring-adjust1 #f)))
            (if (not entry)
                (begin
                  ;; "If search string is empty, use last one." With no
                  ;; ring entry Emacs sets the error and falls on to the
                  ;; C's closing `(if (equal isearch-string "")
                  ;; (setq isearch-success t))` - the string is still
                  ;; empty, so the search stays *successful*. Answering
                  ;; failure here would trip the outer gate in
                  ;; `isearch-search-and-update` and every later typed
                  ;; character would stop searching at all.
                  (set! isearch-error "No previous search string")
                  (list pattern states #t wrapped? case-fold?))
                (let* ((string (car entry))
                       (fold? (if (cdr entry) (cdr entry) case-fold?))
                       (found (isearch-search-from-point
                               ed string new-direction fold?)))
                  (set! isearch-error (if found #f isearch-error))
                  (if found
                      (list string
                            (cons (list pattern here success?) states)
                            #t #f fold?)
                      (list string states #f wrapped? fold?))))))
         (else
          (when turning?
            (when isearch-other-end
              (goto-char isearch-other-end))
            (set! isearch-success #t))
          (set! isearch-barrier (buffer-pt ed))
          (if (equal? pattern "")
              ;; "If search string is empty, ..." - after a direction
              ;; change the C answers success without searching.
              (begin
                (set! isearch-success #t)
                (list pattern
                      (cons (list pattern here success?) states)
                      #t #f case-fold?))
              (let ((edge (and success?
                               (= (buffer-pt ed) isearch-other-end)
                               (not isearch-just-started)
                               (if forward?
                                   (= (buffer-pt ed) (buffer-z ed))
                                   (= (buffer-pt ed) (buffer-beg ed))))))
                (cond
                 (edge
                  ;; "If there's nowhere to advance to, fail (and wrap
                  ;; next time)."
                  (set! isearch-success #f)
                  (set! isearch-error #f)
                  (list pattern states #f wrapped? case-fold?))
                 (else
                  (when (and success?
                             (= (buffer-pt ed) isearch-other-end)
                             (not isearch-just-started))
                    ;; "If repeating a search that found an empty string,
                    ;; ensure we advance."
                    (goto-char (if forward?
                                   (+ (buffer-pt ed) 1)
                                   (- (buffer-pt ed) 1))))
                  (unless success?
                    ;; "Set isearch-wrapped before calling
                    ;; isearch-wrap-function" - `isearch-wrap-pause' is t,
                    ;; so a failed repeat wraps here.
                    (goto-char (if forward? (buffer-beg ed) (buffer-z ed))))
                  (let ((found (isearch-search-from-point
                                ed pattern new-direction case-fold?)))
                    (set! isearch-error (if found #f isearch-error))
                    (if found
                        (list pattern
                              (cons (list pattern here success?) states)
                              #t
                              ;; the wrap is reported for the search that
                              ;; wrapped, not for the next match found
                              ;; after it
                              (if (or turning? success?) #f #t)
                              case-fold?)
                        (list pattern states #f wrapped? case-fold?)))))))))))

    (define (isearch-read-key)
      ;; The search's own read of one key - GNU Emacs's `read_char`,
      ;; which is what isearch reads through, and which folds an ESC
      ;; prefix into a meta event through the `ESC-prefix` keymap.
      ;;
      ;; **The search cannot leave it to the command loop.** `isearch` is
      ;; a command that reads its own keys, and on a terminal `M-p` is
      ;; the two events ESC and `p`: the ESC reached the control-key exit
      ;; below and ended the search, and the command loop then ran `M-p`
      ;; - "M-p is undefined". Measured at a pty: `C-s M-p` left the
      ;; search and said that, so the ring was unreachable from a
      ;; terminal. A window system sends one event with the modifier on
      ;; it, which is why only the terminal showed this.
      ;;
      ;; An ESC followed by a character event is the meta event `kbd`
      ;; builds (`(kbd "M-p")`, and `M-C-a` too: a control character is
      ;; its own code). Anything else means the prefix led nowhere: the
      ;; other key is put back and the ESC itself is the event, as a
      ;; prefix that leads nowhere is two events in `read_key_sequence`.
      ;;
      ;; **Then `function-key-translate`, which `dispatch-key` does for
      ;; the command loop and the search had no equivalent of.** A Gtk
      ;; Return keysym arrives as the *symbol* `return`, not as 13, and
      ;; `function-key-map` is what makes them the same key. Without it
      ;; the RET branch below never matched on Gtk: the search exited
      ;; through the other-key branch, which *puts the key back on
      ;; `unread-command-events*` - and every later search read that key
      ;; first, exited, and put it back again. `C-s` was broken for ever
      ;; after the first search, while every other command went on
      ;; working (they read through `dispatch-key`). Reported by Chris as
      ;; exactly that; reproduced by queueing Return as the Gtk keysym.
      ;; TAB was the same bug one key over: a Gtk `tab` symbol never
      ;; became #\tab for `isearch-printing-char`.
      ;;--------------------------------------------------------------
      (let ((key (function-key-translate (read-key-event (read-wait-ms)))))
        (if (eqv? key 27)
            (let ((next (function-key-translate
                         (read-key-event (read-wait-ms)))))
              (if (and (integer? next) (< next char-alt))
                  (+ next char-meta)
                  (begin
                    (when next
                      (*unread-command-events*
                       (cons next (*unread-command-events*))))
                    27)))
            key)))

    (define (isearch-word-at-point ed)
      ;; The word at point, or the character at point when it is not part
      ;; of one - GNU Emacs's `isearch-yank-word-or-char'.
      ;;--------------------------------------------------------------
      (let* ((point (buffer-pt ed))
             (max (buffer-z ed))
             (c (and (< point max) (fetch-char ed point))))
        (cond
         ((not c) "")
         ((word-char? c)
          (let loop ((i point) (acc '()))
            (let ((ch (and (< i max) (fetch-char ed i))))
              (if (and ch (word-char? ch))
                  (loop (+ 1 i) (cons ch acc))
                  (list->string (reverse acc))))))
         (else (string c)))))

    ;;----------------------------------------------------------------
    ;; The search-mode toggles - `isearch-define-mode-toggle`'s four
    ;; (`isearch.el:2123`), as procedures rather than commands: they run
    ;; from the search's own key loop.
    ;;----------------------------------------------------------------
    ;;
    ;; Each sets `isearch-regexp-function` (or `isearch-regexp`) and then
    ;; the macro's own two lines - `(setq isearch-success t
    ;; isearch-adjusted 'toggle)` - so that the next key typed searches
    ;; from point rather than retrying the old match. The macro also
    ;; `put`s an `isearch-message-prefix` property on the function and
    ;; extends `search-default-mode`'s Custom type; the first is the
    ;; table in `isearch--regexp-function-prefix`, the second belongs to
    ;; Customize (not ported).
    ;;
    ;; `isearch-toggle-case-fold` prints a momentary "case
    ;; insensitive"/"case sensitive" message in Emacs
    ;; (`isearch--momentary-message`, which `sit-for`s a second). There
    ;; is no sit-for here, so the change shows in the prefix's
    ;; "case-sensitive " word instead until the string turns folding off.

    (define (isearch-toggle-regexp)
      ;; "Toggle regexp searching on or off."
      (set! isearch-regexp (not isearch-regexp))
      (when isearch-regexp
        (set! isearch-regexp-function #f))
      (set! isearch-success #t)
      (set! isearch-adjusted 'toggle))

    (define (isearch-toggle-word)
      ;; "Toggle word searching on or off." - "Turning on word search
      ;; turns off regexp mode."
      (set! isearch-regexp-function
            (if (eq? isearch-regexp-function word-search-regexp)
                #f
                word-search-regexp))
      (set! isearch-regexp #f)
      (set! isearch-success #t)
      (set! isearch-adjusted 'toggle))

    (define (isearch-toggle-symbol)
      ;; "Toggle symbol searching on or off."
      (set! isearch-regexp-function
            (if (eq? isearch-regexp-function isearch-symbol-regexp)
                #f
                isearch-symbol-regexp))
      (set! isearch-regexp #f)
      (set! isearch-success #t)
      (set! isearch-adjusted 'toggle))

    (define (isearch-toggle-case-fold)
      ;; "Toggle case sensitivity on or off during incremental search."
      ;; The C stores the symbol `yes`, not `t`, so that
      ;; `isearch-effective-case-fold`'s `(eq ... t)` test does not
      ;; recompute it from the string's characters.
      (set! isearch-case-fold-search
            (if isearch-case-fold-search #f 'yes))
      (set! isearch-success #t)
      (set! isearch-adjusted 'toggle))

    (define-command (isearch-forward . rest)
      "Do incremental search forward.
With a prefix argument, do a regular expression search instead.
See the command `isearch-forward' for more information."
      (interactive (list (current-prefix-arg)))
      (isearch #t (and (pair? rest) (car rest) #t) #f))

    (define-command (isearch-backward . rest)
      "Do incremental search backward.
With a prefix argument, do a regular expression search instead."
      (interactive (list (current-prefix-arg)))
      (isearch #f (and (pair? rest) (car rest) #t) #f))

    (define-command (isearch-forward-regexp . rest)
      "Do incremental search forward for regular expression.
With a prefix argument, do a regular string search instead.
Like ordinary incremental search except that your input is treated
as a regexp."
      (interactive (list (current-prefix-arg)))
      (isearch #t (not (and (pair? rest) (car rest))) #f))

    (define-command (isearch-backward-regexp . rest)
      "Do incremental search backward for regular expression.
With a prefix argument, do a regular string search instead."
      (interactive (list (current-prefix-arg)))
      (isearch #f (not (and (pair? rest) (car rest))) #f))

    (define-command (isearch-forward-word . rest)
      "Do incremental search forward for a sequence of words.
With a prefix argument, do a regular string search instead."
      (interactive (list (current-prefix-arg)))
      (isearch #t #f (if (and (pair? rest) (car rest))
                         #f
                         word-search-regexp)))

    (define-command (isearch-forward-symbol . rest)
      "Do incremental search forward for a symbol."
      (interactive (list (current-prefix-arg)))
      (isearch #t #f isearch-symbol-regexp))

    ;; The keys GNU Emacs binds the searches to, beside the commands: C-s
    ;; and C-r, and their regexp forms C-M-s and C-M-r.
    (define-key *default-keymap* (kbd "C-s") isearch-forward)
    (define-key *default-keymap* (kbd "C-r") isearch-backward)
    (define-key *default-keymap* (kbd "C-M-s") isearch-forward-regexp)
    (define-key *default-keymap* (kbd "C-M-r") isearch-backward-regexp)

    (define (minibuffer-lazy-highlight-setup highlight cleanup transform
                                             regexp case-fold)
      ;; GNU Emacs's `minibuffer-lazy-highlight-setup' (isearch.el:4507):
      ;; "Set up minibuffer for lazy highlight of matches in the original
      ;; window." The answer is a closure to put on
      ;; `minibuffer-setup-hook', which is how `query-replace-read-args'
      ;; uses it.
      ;;
      ;; As the minibuffer's text changes, the buffer being replaced in is
      ;; searched for what has been typed so far and each match gets a
      ;; `lazy-highlight' overlay - the same `isearch-lazy-highlight-update'
      ;; the search itself runs, aimed at the window the minibuffer was
      ;; entered from (the C's `with-minibuffer-selected-window'). That is
      ;; what lights up the buffer as you type M-%, and what lights it
      ;; again when M-p brings a previous answer back into the minibuffer.
      ;;
      ;; HIGHLIGHT nil, or a minibuffer already active, sets up nothing:
      ;; the C's own two early exits. TRANSFORM turns the minibuffer's
      ;; text into the search string, `query-replace-read-args' passing
      ;; one that splits a FROM/TO pair apart and settles the case
      ;; folding; REGEXP and CASE-FOLD are what it then searches with.
      ;;
      ;; Not ported: the match count the C shows after the prompt
      ;; (`minibuffer-lazy-count-format' over `isearch-lazy-count-total'),
      ;; and the FILTER it adds to `isearch-filter-predicate' for a
      ;; region.
      ;;
      ;; CLEANUP is the C's `unwind' argument: the C deletes the overlays
      ;; itself only when it is true, and otherwise leaves
      ;; `lazy-highlight-cleanup' to decide. Either way the `unwind'
      ;; closure here takes the after-change hook off again, which the C
      ;; does by hand for the same reason - the hook list is global here
      ;; where Emacs's is buffer-local to the minibuffer.
      ;;--------------------------------------------------------------
      (if (or (not highlight) (minibufferp))
          (lambda () #f)
          (let ((buffer (current-buffer))
                ;; the window the minibuffer was entered from, which is
                ;; the one whose matches light up
                (window (frame-selected-window (*current-frame*))))
            (lambda ()
              (define (update!)
                ;; The hook is global here where the C's is buffer-local to
                ;; the minibuffer, so it is asked whether a minibuffer is
                ;; being read at all - without this it fires for the edits
                ;; of any buffer, and `minibuffer-contents' has nothing to
                ;; answer with once the minibuffer is gone.
                (when (minibufferp)
                  (let ((pattern (transform (minibuffer-contents))))
                    (isearch-lazy-highlight-update
                     buffer window pattern case-fold
                     (if regexp pattern (regexp-quote pattern))))
                  (render! (*current-frame*))))
              (define (after-change beg end old-length)
                (update!))
              (define (unwind)
                (*after-change-functions*
                 (let loop ((l (*after-change-functions*)) (acc '()))
                   (cond ((null? l) (reverse acc))
                         ((eq? (car l) after-change) (loop (cdr l) acc))
                         (else (loop (cdr l) (cons (car l) acc))))))
                (lazy-highlight-cleanup cleanup))
              (*after-change-functions*
               (cons after-change (*after-change-functions*)))
              (*minibuffer-exit-hook*
               (cons unwind (*minibuffer-exit-hook*)))
              ;; and once for what is already in the minibuffer
              (update!)))))


    ;;----------------------------------------------------------------
    ;; Hidden text (`isearch.el:3795-3932')
    ;;
    ;; `search-invisible' makes the search aware of invisible text: a
    ;; nil value skips it, `open' opens the overlays that allow it
    ;; (`outline.el`/`hideshow.el` set `isearch-open-invisible'), and a
    ;; `t' value matches through it. `isearch-range-invisible' is the
    ;; range test; `isearch-filter-visible' is the predicate wrapped
    ;; around each match.
    ;;
    ;; **The renderer's `invisible' handling is separate**, and newer:
    ;; it hides text on screen (magit's collapsed sections). This is
    ;; the search's view of the same text, which is why
    ;; `magit-section' asks it before opening a section around a
    ;; match.
    ;;
    ;; **Placement**: Emacs's section sits near the end of isearch.el,
    ;; after the main search functions; it is the same place here.
    ;;--------------------------------------------------------------

    (define (isearch-intersects-p start0 end0 start1 end1)
      "Return t if regions START0..END0 and START1..END1 intersect."
      (or (and (>= start0 start1) (< start0 end1))
          (and (> end0 start1) (<= end0 end1))
          (and (>= start1 start0) (< start1 end0))
          (and (> end1 start0) (<= end1 end0))))

    (define isearch-opened-overlays '())
    ;; ^ `isearch-opened-overlays' (`isearch.el:3796`): "List of overlays
    ;; opened during Isearch." A `defvar`; plain here (nothing binds it
    ;; dynamically, it is `set!` and pushed onto).

    (define isearch-hidden #f)
    ;; ^ `isearch-hidden' (`isearch.el:3797`): "Non-nil if the current
    ;; match is not visible."

    (define-custom isearch-hide-immediately #t
      "If non-nil, hide again the invisible text that the search
    has made temporarily visible, if it is already gone from the
    current match.

    If nil, keep the invisible text visible until the search is done,
    even if the text is not part of the current match.

    This applies only to text hidden with `invisible' text properties.
    Text hidden with overlays is hidden again as soon as the current
    match is no longer inside these overlays.

    See also `search-invisible'."
      :type 'boolean)

    (define (isearch-open-overlay-temporary ov)
      (if (overlay-get ov 'isearch-open-invisible-temporary)
          ;; Some modes would want to open the overlays temporary during
          ;; isearch in their own way, they should set the overlay's
          ;; `isearch-open-invisible-temporary' property to a function
          ;; doing this.
          ((overlay-get ov 'isearch-open-invisible-temporary) ov #f)
          ;; Store the values for the `invisible' property, and then set
          ;; it to nil. This way the text hidden by this overlay becomes
          ;; visible.
          (begin
            (overlay-put ov 'isearch-invisible (overlay-get ov 'invisible))
            (overlay-put ov 'invisible #f))))

    ;; This is called at the end of isearch. It will open the overlays
    ;; that contain the latest match.
    (define (isearch-open-necessary-overlays ov)
      (when (overlay-buffer ov)
        (let ((inside-overlay (and (> (point) (overlay-start ov))
                                   (<= (point) (overlay-end ov))))
              ;; If this exists it means that the overlay was opened
              ;; using this function, not by us tweaking the overlay
              ;; properties.
              (fct-temp (overlay-get ov 'isearch-open-invisible-temporary)))
          (when (or inside-overlay (not fct-temp))
            ;; restore the values for the `invisible' properties.
            (overlay-put ov 'invisible (overlay-get ov 'isearch-invisible))
            (overlay-put ov 'isearch-invisible #f))
          (if inside-overlay
              ((overlay-get ov 'isearch-open-invisible) ov)
              (if fct-temp
                  (fct-temp ov #t))))))

    ;; This is called when exiting isearch. It closes the temporary
    ;; opened overlays, except the ones that contain the latest match.
    (define (isearch-clean-overlays)
      (when (pair? isearch-opened-overlays)
        (mapc isearch-open-necessary-overlays isearch-opened-overlays)
        (set! isearch-opened-overlays '())
        #f))

    ;; Verify if the current match is outside of each element of
    ;; `isearch-opened-overlays', if so close that overlay.
    (define (isearch-close-unnecessary-overlays beg end)
      (let ((overlays isearch-opened-overlays))
        (set! isearch-opened-overlays '())
        (dolist (ov overlays)
          (when (overlay-buffer ov)
            (if (isearch-intersects-p beg end (overlay-start ov)
                                      (overlay-end ov))
                (push ov isearch-opened-overlays)
                (let ((fct-temp
                       (overlay-get ov 'isearch-open-invisible-temporary)))
                  (if fct-temp
                      ;; If this exists it means that the overlay was
                      ;; opened using this function, not by us tweaking
                      ;; the overlay properties.
                      (fct-temp ov #t)
                      (begin
                        (overlay-put ov 'invisible
                                     (overlay-get ov 'isearch-invisible))
                        (overlay-put ov 'isearch-invisible #f)))))))))

    (define (%isearch-position pos)
      ;; Emacs's arithmetic accepts markers; Scheme's does not.
      (if (markerp pos) (marker-position pos) pos))

    (define (isearch-range-invisible beg end)
      "Return t if all the text from BEG to END is invisible."
      (set! beg (%isearch-position beg))
      (set! end (%isearch-position end))
      (when-e (not (= beg end))
        ;; Check that invisibility runs up to END.
        (save-excursion
          (goto-char beg)
          (let (;; can-be-opened keeps track if we can open some overlays.
                (can-be-opened (memq (search-invisible) '(open can-be-opened)))
                ;; the list of overlays that could be opened
                (crt-overlays '()))
            (when (and can-be-opened (isearch-hide-immediately)
                       (not (eq? (search-invisible) 'can-be-opened)))
              (isearch-close-unnecessary-overlays beg end))
            ;; If the following character is currently invisible,
            ;; skip all characters with that same `invisible' property value.
            ;; Do that over and over.
            (while-e (and (< (point) end) (invisible-p (point)))
              (if (invisible-p (get-text-property (point) 'invisible))
                  (begin
                    (goto-char (next-single-property-change (point) 'invisible
                                                            #f end))
                    ;; if text is hidden by an `invisible' text property
                    ;; we cannot open it at all.
                    (set! can-be-opened #f))
                  (begin
                    (when can-be-opened
                      (let ((overlays (overlays-at (point)))
                            (ov-list '())
                            (o #f)
                            (invis-prop #f))
                        (while-e (pair? overlays)
                          (set! o (car overlays))
                          (set! invis-prop (overlay-get o 'invisible))
                          (if (invisible-p invis-prop)
                              (if (overlay-get o 'isearch-open-invisible)
                                  (set! ov-list (cons o ov-list))
                                  ;; We found one overlay that cannot be
                                  ;; opened, that means the whole chunk
                                  ;; cannot be opened.
                                  (set! can-be-opened #f)))
                          (set! overlays (cdr overlays)))
                        (if can-be-opened
                            ;; It makes sense to append to the open
                            ;; overlays list only if we know that this is
                            ;; t.
                            (set! crt-overlays
                                  (append ov-list crt-overlays)))))
                    (goto-char (next-overlay-change (point)))))
              )
            ;; See if invisibility reaches up thru END.
            (if (>= (point) end)
                (if (and can-be-opened (pair? crt-overlays))
                    (begin
                      (unless (eq? (search-invisible) 'can-be-opened)
                        (set! isearch-opened-overlays
                              (append isearch-opened-overlays crt-overlays))
                        (mapc isearch-open-overlay-temporary crt-overlays))
                      #f)
                    (begin (set! isearch-hidden #t) #t))
                #f)))))

    (define (isearch-filter-visible beg end)
      "Return non-nil if text between BEG and END is deemed visible by Isearch.
    This function is intended to be used as `isearch-filter-predicate'.
    It returns non-nil if the text between BEG and END is visible to
    Isearch, at least partially, as determined by `isearch-range-invisible'.
    If `search-invisible' is t, which allows Isearch matches inside
    invisible text, this function will always return non-nil, regardless
    of what `isearch-range-invisible' says."
      (set! beg (%isearch-position beg))
      (set! end (%isearch-position end))
      (and (not (text-property-not-all beg end 'inhibit-isearch #f))
           (or (eq? (search-invisible) #t)
               (not (isearch-range-invisible beg end)))))

    ;; GNU Emacs's `isearch-filter-predicate` (`isearch.el:233`):
    ;; "Function to test for text properties in the search area."  A
    ;; normal variable Emacs modes `setq-local` (`magit-mode` does), so
    ;; the parameter is the global value and the accessor pair carries
    ;; the buffer-local slot.
    (define *isearch-filter-predicate* (make-parameter isearch-filter-visible))
    (define (isearch-filter-predicate)
      (buffer-local-value (current-buffer) 'isearch-filter-predicate
                          (*isearch-filter-predicate*)))
    (define (set!isearch-filter-predicate value)
      (set-buffer-local-value! (current-buffer) 'isearch-filter-predicate value))
    ))
