;; Tests for `(schemacs core warnings)': GNU Emacs's `warnings.el`.
;;
;; Every expectation below is `emacs -Q --batch' on Emacs 31.1 answering
;; the same calls, except where the test display's icon preference is
;; named - Emacs on a GUI picks an image, and this tree's icons have no
;; images (see `core/icons.scm`).

(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display noninteractive after-init-time)
 (only (schemacs buffer)
       allocate-buffer *buffer-list* *current-buffer* get-buffer
       buffer-read-only? with-current-buffer)
 (only (schemacs frame)
       *current-frame* *echo-area-buffer* *frame-list*
       *default-frame-alist* window-buffer
       new-frame frame-selected-window set-window-buffer!)
 (only (schemacs window) get-buffer-window)
 (only (schemacs editfns) point-min point-max buffer-substring)
 (only (schemacs intervals) get)
 (only (schemacs core icons) icon-string)
 (only (schemacs core warnings)
       display-warning lwarn warn
       warning-numeric-level warning-suppress-p
       warning-levels warning-level-aliases
       display-warning-minimum-level log-warning-minimum-level
       warning-minimum-level warning-suppress-types
       delay-warning delayed-warnings-list collapse-delayed-warnings
       display-delayed-warnings *warning-inhibit-types* *warning-series*))

;;----------------------------------------------------------------
;; A frame and a display, as the tty suite makes them
;;----------------------------------------------------------------

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (with-editor init? thunk)
  ;; A fresh buffer list and a frame over a 24x80 screen, with
  ;; `after-init-time' set or not - which is the whole question
  ;; `display-warning' asks first.
  ;;
  ;; `after-init-time' is a plain variable, not a parameter, so it is
  ;; set and restored rather than `parameterize`d.
  ;;--------------------------------------------------------------
  (let ((saved after-init-time))
    (set! after-init-time init?)
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (parameterize ((*buffer-list* '())
                       (*current-buffer* #f)
                       (*current-frame* #f)
                       (*frame-list* '())
                       (*warning-series* #f)
                       (*warning-inhibit-types* '()))
          (let* ((ed (allocate-buffer))
                 (frame (new-frame ed 24 80)))
            (parameterize ((*current-frame* frame)
                           (*echo-area-buffer* #f))
              (set-window-buffer! (frame-selected-window frame) ed)
              (*current-buffer* ed)
              (thunk frame ed)))))
      (lambda () (set! after-init-time saved)))))

(define (warnings-text)
  (let ((b (get-buffer "*Warnings*")))
    (and b (with-current-buffer b
             (buffer-substring (point-min) (point-max))))))

;;----------------------------------------------------------------
;; Levels
;;----------------------------------------------------------------

(test-begin "schemacs_editor_warnings")

(test-equal "the four level strings are Emacs's"
  '("Emergency%s: " "Error%s: " "Warning%s: " "Debug%s: ")
  (map (lambda (l) (list-ref (assq l warning-levels) 1))
       '(:emergency :error :warning :debug)))

;; `:emergency` has `ding` in its FUNCTION slot - a procedure here, where
;; Emacs holds the symbol.
(test-assert "the emergency level's function is ding"
  (procedure? (list-ref (assq ':emergency warning-levels) 2)))
(test-equal "only the emergency level carries a function"
  '(#t #f #f #f)
  (map (lambda (l) (>= (length (assq l warning-levels)) 3))
       '(:emergency :error :warning :debug)))

;; Measured: `(warning-numeric-level :emergency)` is 4, `:warning` 2,
;; `:debug` 1, and an unknown level 0 (`(length nil)`).
(test-equal "the numeric levels count down the list"
  '(4 3 2 1 0)
  (list (warning-numeric-level ':emergency)
        (warning-numeric-level ':error)
        (warning-numeric-level ':warning)
        (warning-numeric-level ':debug)
        (warning-numeric-level ':nonsense)))

(test-equal "`warning-levels` is a risky local variable, as the C marks it"
  #t (get 'warning-levels 'risky-local-variable))

;; `(make-obsolete-variable 'warning-level-aliases 'warning-levels
;; "28.1")` (`warnings.el:72`): `(list current-name access-type when)`.
(test-equal "the XEmacs level aliases are marked obsolete"
  (list 'warning-levels "28.1")
  (let ((v (get 'warning-level-aliases 'byte-obsolete-variable)))
    (list (list-ref v 0) (list-ref v 2))))

;; `define-obsolete-variable-alias` shares the parameter object, so the
;; old name and the new are one box: what Emacs's `defvaralias` means.
(test-equal "the obsolete level names alias the new ones"
  '(#t #t)
  (list (eq? display-warning-minimum-level warning-minimum-level)
        (procedure? log-warning-minimum-level)))

;;----------------------------------------------------------------
;; The suppression predicate
;;----------------------------------------------------------------

;; Measured: `(t t nil nil t)` for the five cases in `warnings.el`'s
;; docstring rules.
(test-equal "a suppress element matches a symbol or an initial segment"
  '(#t #t #f #f #t)
  (list (warning-suppress-p 'foo '((foo)))
        (warning-suppress-p '(foo bar) '((foo)))
        (warning-suppress-p '(foo bar) '((foo bar baz)))
        (warning-suppress-p 'foo '((foo bar)))
        (warning-suppress-p '(foo) '((foo)))))

(test-equal "an empty or nil suppression list suppresses nothing"
  '(#f #f)
  (list (warning-suppress-p 'foo '())
        (warning-suppress-p 'foo #f)))

;;----------------------------------------------------------------
;; The delayed warnings - `subr.el`'s half, placed here
;;----------------------------------------------------------------

;; Before `after-init-time` a warning is queued; the queue is
;; `(TYPE MESSAGE LEVEL BUFFER-NAME)`, newest first.
(test-equal "before init, a warning is delayed, not displayed"
  '(((test "early" #f #f)) #f)
  (with-editor #f
    (lambda (frame ed)
      (set! delayed-warnings-list '())
      (display-warning 'test "early")
      (list delayed-warnings-list (warnings-text)))))

;; Measured on Emacs: the C pushes, so the collapse walks the list
;; newest-first, folds adjacent duplicates, and `nreverse`s the result.
;; Two "one" warnings then a "two" give `((b ...) (a ... [2 times]))`.
(test-equal "collapse folds adjacent duplicates, newest first"
  '((b "two" #f #f) (a "one [2 times]" #f #f))
  (with-editor #f
    (lambda (frame ed)
      (set! delayed-warnings-list '())
      (delay-warning 'a "one")
      (delay-warning 'a "one")
      (delay-warning 'b "two")
      (collapse-delayed-warnings)
      delayed-warnings-list)))

;; The hook displays the queue and empties it. In batch the display is
;; the `message` arm, which is what logs the text into `*Warnings*`.
(test-equal "display-delayed-warnings drains the queue"
  '(#t "Warning (late): hello\n")
  (with-editor #t
    (lambda (frame ed)
      (dynamic-wind
        (lambda () (set! noninteractive #t))
        (lambda ()
          (set! delayed-warnings-list '())
          (delay-warning 'late "hello")
          (display-delayed-warnings)
          (list (null? delayed-warnings-list) (warnings-text)))
        (lambda () (set! noninteractive #f))))))

;;----------------------------------------------------------------
;; The `*Warnings*` buffer, batch and interactive
;;----------------------------------------------------------------

;; Measured on Emacs 31.1 in batch: the buffer accumulates
;; "Warning (test): hello\n", then "Error (test): deep\n", then
;; `lwarn`'s "Warning (lw): a b c\n", then `warn`'s
;; "Warning (emacs): plain 7\n". No button is inserted when
;; `noninteractive` is non-nil (`warnings.el:339`).
(test-equal "the batch end prints and logs Emacs's lines"
  (string-append "Warning (test): hello\n"
                 "Error (test): deep\n"
                 "Warning (lw): a b c\n"
                 "Warning (emacs): plain 7\n")
  (with-editor #t
    (lambda (frame ed)
      (dynamic-wind
        (lambda () (set! noninteractive #t))
        (lambda ()
          (display-warning 'test "hello")
          (display-warning '(test sub) "deep" ':error)
          (lwarn 'lw ':warning "a %s c" "b")
          (warn "plain %d" 7)
          (warnings-text))
        (lambda () (set! noninteractive #f))))))

;; Interactively the buffer is created read-only, with a suppress button
;; in front of each warning. The button's string is this tree's icon for
;; it - Emacs on a GUI draws an image and on a terminal the same symbol
;; form.
(test-equal "the interactive buffer is read-only, with the button and the text"
  (list #t
        (string-append (icon-string 'warnings-suppress) " "
                       "Warning (itest): hi\n"))
  (with-editor #t
    (lambda (frame ed)
      (display-warning 'itest "hi")
      (list (buffer-read-only? (get-buffer "*Warnings*"))
            (warnings-text)))))

;; `warning--display-buffer` shows it: a window appears over the frame.
(test-assert "the interactive warning is put in a window"
  (with-editor #t
    (lambda (frame ed)
      (display-warning 'itest "hi")
      (let ((w (get-buffer-window (get-buffer "*Warnings*") #t)))
        (and w (eq? (window-buffer w) (get-buffer "*Warnings*")))))))

;; A suppressed type is still *logged*, but its buffer is not displayed
;; (`warnings.el:376-380`).
(test-equal "a suppressed type logs but does not display"
  ;; The button is part of the logged text: `noninteractive` is nil and
  ;; the type is not `bytecomp`, so `warnings.el:339` inserts it.
  (list (string-append (icon-string 'warnings-suppress) " "
                       "Warning (itest): hi\n")
        #f)
  (with-editor #t
    (lambda (frame ed)
      (parameterize ((warning-suppress-types '((itest))))
        (display-warning 'itest "hi")
        (list (warnings-text)
              (get-buffer-window (get-buffer "*Warnings*") #t))))))

;; `warning-inhibit-types` stops the warning before the buffer is even
;; reached, whichever side of `after-init-time` it is raised on
;; (`warnings.el:296`, `:310`).
(test-equal "an inhibited type is not logged at all"
  '(#f ())
  (with-editor #t
    (lambda (frame ed)
      (set! delayed-warnings-list '())
      (parameterize ((*warning-inhibit-types* '((itest))))
        (display-warning 'itest "hi")
        (list (get-buffer "*Warnings*")
              delayed-warnings-list)))))

(test-end "schemacs_editor_warnings")
