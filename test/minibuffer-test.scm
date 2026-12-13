(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-eq test-begin test-end)
 (only (guile) setvbuf)
 (prefix (schemacs minibuffer) mi:)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) *minibuffer* new-frame *current-frame*
       *echo-area-buffer* *default-frame-alist* frame-selected-window
       set-window-buffer!)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set-buffer-local-value! with-current-buffer)
 ;; The seam `indent-for-tab-command` calls `completion-at-point`
 ;; through; `(schemacs minibuffer)` installs it from this library.
 (only (schemacs indent) *completion-at-point-function*)
 (only (schemacs editfns) insert goto-char point-max point point-min
       buffer-substring-no-properties)
 (only (schemacs subr) user-error error-message-string))

;; Unbuffered output, so a run that hangs shows where it got to.
(setvbuf (current-output-port) 'none)

;; Regression tests for the completion *styles* in `(schemacs editor
;; minibuffer)', which is GNU Emacs's `minibuffer.el'.
;;
;; A style is a way of completing, and the point of having a list of them
;; is that the first that finds anything wins - so the tests are as much
;; about the *walk* as about either style.
;;
;; POINT is where in the string the completion is happening; it is the end
;; of the string throughout, which is where a minibuffer prompt has it.

(test-begin "schemacs_editor_minibuffer_styles")

;; The styles that exist, in the alist Emacs dispatches through.
(test-equal '(basic substring)
  (map car (mi:completion-styles-alist)))

;; Prefix completion: what the text could become, and point at the end of
;; it - a *pair*, because a style may put point somewhere else.
(test-equal '("foo" . 3)
  (mi:completion-try-completion "fo" '("foo" "food") #f 2))

;; `#t` when what was typed is already the only completion, which is how a
;; caller knows there is nothing to insert.
(test-equal #t
  (mi:completion-try-completion "foo" '("foo") #f 3))

(test-equal #f
  (mi:completion-try-completion "zz" '("foo") #f 2))

;; The list of candidates, with the *base size* in the last cdr - the
;; length of the text the completion starts from, which is how a caller
;; learns how much of what was typed the completion replaces.
(test-equal '(("foo" "food") . 0)
  (let ((answer (mi:completion-all-completions "fo" '("foo" "food") #f 2)))
    (cons (list-head answer 2) (cdr (last-pair answer)))))

;; `substring' completes the string *wherever* it appears, which is the
;; whole difference from `basic': "oo" is not a prefix of anything here,
;; and `basic' alone finds nothing.
(test-equal #f
  (parameterize ((mi:*completion-styles* '(basic)))
    (mi:completion-all-completions "oo" '("foo" "bar") #f 2)))

(test-equal '(("foo") . 0)
  (let ((answer (mi:completion-all-completions "oo" '("foo" "bar") #f 2)))
    (cons (list-head answer 1) (cdr (last-pair answer)))))

;; ...and completing gives the *match* rather than a longer version of the
;; input, because a substring match is not a prefix of what was typed.
(test-equal '("foo" . 3)
  (mi:completion-try-completion "oo" '("foo" "bar") #f 2))

;; The walk: `basic' first, and `substring' only reached because `basic'
;; found nothing. Taking `basic' away leaves `substring' to answer.
(test-equal '("foo" . 3)
  (parameterize ((mi:*completion-styles* '(basic substring)))
    (mi:completion-try-completion "oo" '("foo") #f 2)))

(test-equal #f
  (parameterize ((mi:*completion-styles* '(basic)))
    (mi:completion-try-completion "oo" '("foo") #f 2)))

;; A style that is not in the alist is an error rather than a silent skip,
;; as in Emacs.
(test-equal #t
  (guard (ex (else #t))
    (parameterize ((mi:*completion-styles* '(no-such-style)))
      (mi:completion-try-completion "a" '("abc") #f 1))
    #f))

;; `completion-boundaries' is a table's answer to "where does the text you
;; are completing begin", and a plain list has no opinion.
(test-equal '(0 . 0)
  (mi:completion-boundaries "abc" '("abc") #f ""))

(test-end "schemacs_editor_minibuffer_styles")

;;----------------------------------------------------------------------
;; Defaults, "future history", and the history command's failures
;; (`simple.el:3059' `goto-history-element', which the prompt record
;; gives its two bookkeeping slots). Emacs cannot be asked these in
;; batch - `read-from-minibuffer' there takes the noninteractive arm and
;; never runs the history commands - so the expectations are the C's,
;; read clause for clause; the values of a prompt with no defaults
;; (`End of history; no default available') and the `user-error'
;; messages are Emacs's own strings.
;;----------------------------------------------------------------------

(define (with-prompt default entries thunk)
  (let* ((ed (allocate-buffer))
         (mb (mi:make<minibuffer> ed "" mi:minibuffer-local-map default
                                  (mi:make<history> entries) 0 #f)))
    (parameterize ((*minibuffer* mb) (*current-buffer* ed))
      (insert "typed")
      (goto-char (point-max))
      (thunk mb))))

(define (typed mb)
  (mi:minibuffer-contents-no-properties mb))

(define (message-of thunk)
  (guard (e (#t (error-message-string e)))
    (thunk)))

(test-begin "schemacs_editor_minibuffer_defaults")

(test-equal "a positive NABS takes the Nth history entry"
  '("h1" "h2")
  (with-prompt '("d1" "d2") '("h1" "h2")
    (lambda (mb)
      (mi:goto-history-element 1)
      (let ((one (typed mb)))
        (mi:goto-history-element 2)
        (list one (typed mb))))))
(test-equal "0 returns to what was typed"
  "typed"
  (with-prompt '("d1" "d2") '("h1" "h2")
    (lambda (mb)
      (mi:goto-history-element 1)
      (mi:goto-history-element 0)
      (typed mb))))
(test-equal "a negative NABS takes the Nth default"
  '("d1" "d2")
  (with-prompt '("d1" "d2") '("h1" "h2")
    (lambda (mb)
      (mi:goto-history-element -1)
      (let ((one (typed mb)))
        (mi:goto-history-element -2)
        (list one (typed mb))))))
(test-equal "past the last default is a user-error"
  "End of defaults; no next item"
  (with-prompt '("d1" "d2") '("h1" "h2")
    (lambda (mb)
      (message-of (lambda () (mi:goto-history-element -3))))))
(test-equal "past the oldest history entry is a user-error"
  "Beginning of history; no preceding item"
  (with-prompt '("d1") '("h1" "h2")
    (lambda (mb)
      (message-of (lambda () (mi:goto-history-element 3))))))
(test-equal "with no defaults, only the history error names them"
  "End of history; no default available"
  (with-prompt #f '("h1")
    (lambda (mb)
      (message-of (lambda () (mi:goto-history-element -1))))))
(test-equal "the add function is called once, when the defaults run out"
  (list '("x" "y") 1)
  (let ((calls 0))
    (with-prompt '() '()
      (lambda (mb)
        (parameterize ((mi:*minibuffer-default-add-function*
                        (lambda () (set! calls (+ calls 1)) '("x" "y"))))
          (mi:goto-history-element -1)
          (mi:goto-history-element -2)
          (list (mi:minibuffer-default mb) calls))))))
(test-equal "a buffer-local add function wins over the parameter"
  "L1"
  (with-prompt '() '()
    (lambda (mb)
      (set-buffer-local-value! (*current-buffer*)
                               'minibuffer-default-add-function
                               (lambda () '("L1")))
      (mi:goto-history-element -1)
      (typed mb))))

(test-end "schemacs_editor_minibuffer_defaults")

(test-begin "schemacs_editor_minibuffer_history_variables")

;; Emacs's HISTORY argument: a symbol names the history, a cons
;; `(symbol . position)' names it and the starting position.
(let ((cell (mi:history-variable 'schemacs-test-history)))
  (test-assert "a symbol resolves to a history record"
               (mi:history? cell))
  (test-eq "and the same symbol answers the same record"
           cell (mi:history-variable 'schemacs-test-history))
  (test-eq "its history starts empty"
           '() (mi:%history-cell-entries cell))
  (mi:%history-cell-add! cell "one")
  (mi:%history-cell-add! cell "two")
  (test-equal "adding prepends like the minibuffer does"
              '("two" "one")
              (mi:%history-cell-entries cell))
  (let ((resolved (mi:%resolve-history 'schemacs-test-history)))
    (test-eq "resolving a symbol answers its record"
             cell (car resolved))
    (test-equal "at position zero"
                0 (cdr resolved)))
  (let ((resolved (mi:%resolve-history (cons 'schemacs-test-history 2))))
    (test-eq "resolving (symbol . position) answers its record"
             cell (car resolved))
    (test-equal "and the position"
                2 (cdr resolved))))

(test-eq "nil resolves to the default history"
         #t
         (let ((resolved (mi:%resolve-history #f)))
           (and (mi:history? (car resolved)) (zero? (cdr resolved)))))
(test-eq "t resolves to no history"
         #t
         (car (mi:%resolve-history #t)))
(test-eq "a history record passes through"
         #t
         (let ((r (mi:make<history> '("x"))))
           (eq? r (car (mi:%resolve-history r)))))

;; A history that is dynamically bound per read registers get/set
;; procedures, so the minibuffer writes through the binding.
(let ((parameter (make-parameter '("first"))))
  (mi:register-history-parameter! 'schemacs-test-parameter parameter)
  (let ((cell (car (mi:%resolve-history 'schemacs-test-parameter))))
    (test-equal "a parameter-backed history reads the parameter"
                '("first")
                (mi:%history-cell-entries cell))
    (mi:%history-cell-add! cell "second")
    (test-equal "and adding writes through the parameter"
                '("second" "first")
                (parameter))))

(test-end "schemacs_editor_minibuffer_history_variables")

;;--------------------------------------------------------------------
;; `completion-at-point` and the seam `indent-for-tab-command` reaches it
;; through
;;
;; "TAB ... completes the text at point" when `tab-always-indent' is
;; `complete` (`indent.el:195`): the arm calls `completion-at-point`,
;; which is this library's command, through a seam `(schemacs indent)`
;; declares. Until 2026-12-12 nothing installed it, so the seam raised
;; "completion-at-point is not ported" although the command existed.

(test-begin "schemacs_editor_minibuffer_completion_at_point")

(test-assert "the completion-at-point seam is installed"
             (eq? (*completion-at-point-function*) mi:completion-at-point))

;; `completion-at-point` passes START as a *marker*
;; (`minibuffer.el:3340`), and Emacs's `<=` coerces it; Scheme's does not.
;; Calling the seam is what TAB's arm does.
(test-equal '("apple" #t)
  (let ((ed (allocate-buffer)))
    (current-display (make <test-display>))
    (*default-frame-alist* '())
    (let ((frame (new-frame ed 24 80)))
      (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                     (*current-buffer* ed))
        (set-window-buffer! (frame-selected-window frame) ed)
        (with-current-buffer ed (insert "app"))
        (parameterize ((mi:*completion-at-point-functions*
                        (list (lambda ()
                                (list (point-min) (point) (list "apple"))))))
          (let ((result (mi:completion-at-point)))
            (list (with-current-buffer ed
                    (buffer-substring-no-properties (point-min) (point-max)))
                  result)))))))

(test-end "schemacs_editor_minibuffer_completion_at_point")
