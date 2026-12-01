;; Tests for `(schemacs lpr)': GNU Emacs's `lisp/lpr.el'.
;;
;; Every expectation below is `emacs -Q --batch' on Emacs 31.1 answering
;; the same calls, with one substitution: the printer program is `cat',
;; which every machine has, so the "spooled" text is the child's output
;; and the test can read it back from the echo message. `false' is the
;; failing printer, for the error arm.

(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs lpr)
       print-region-1 print-region-new-buffer printify-region
       lpr-eval-switch lpr-flatten-list
       lpr-command lpr-add-switches lpr-switches lpr-headers-switches
       lpr-page-header-program lpr-page-header-switches printer-name)
 (only (schemacs buffer)
       *current-buffer* get-buffer-create erase-buffer with-current-buffer
       buffer-name set!buffer-tab-width)
 (only (schemacs editfns)
       insert point-min point-max buffer-string *message-function*)
 (only (schemacs fns) concat))

(setvbuf (current-output-port) 'none)

;; ------------------------------------------------------------------
;; A buffer with TEXT current, the message captured, and `cat' as the
;; printer
;; ------------------------------------------------------------------

(define captured #f)

(define (with-lpr-buffer text thunk)
  ;; A buffer holding TEXT, current, with `message` captured and `cat'
  ;; as the printer. The spool buffer is reused by name, so each call
  ;; empties it.
  ;;--------------------------------------------------------------
  (set! captured #f)
  (parameterize ((*current-buffer* #f)
                 (*message-function* (lambda (text) (set! captured text)))
                 (lpr-command "cat")
                 (lpr-add-switches #f)
                 (lpr-switches '())
                 (lpr-headers-switches #f)
                 (lpr-page-header-program "pr")
                 (lpr-page-header-switches '("-h" "%s" "-F"))
                 (printer-name #f))
    (let ((b (get-buffer-create "*lpr-test*")))
      (with-current-buffer b
        (erase-buffer)
        (insert text))
      (parameterize ((*current-buffer* b))
        (thunk b)))))

(test-begin "schemacs_editor_lpr")

;; ------------------------------------------------------------------
;; `lpr-eval-switch' (`lpr.el:323')
;; ------------------------------------------------------------------

;; Measured: ("x" "y" nil "a-b" nil) - a string passes, a function is
;; called, a symbol is its value (nil for `lpr-switches`), a cons is
;; the function with its arguments, and anything else is nil. A cons
;; whose car is not a function (`("a" "b")`) errors in Emacs, and
;; applying a string errors here too.
(test-equal "eval-switch passes strings, calls procedures, reads symbols"
  (list "x" "y" '() "a-b" #f)
  (with-lpr-buffer ""
    (lambda (b)
      (list (lpr-eval-switch "x")
            (lpr-eval-switch (lambda () "y"))
            (lpr-eval-switch 'lpr-switches)
            (lpr-eval-switch (cons concat (list "a" "-" "b")))
            (lpr-eval-switch 42)))))

;; Measured: ("-x" "-y" "-z") - nil is dropped, lists are flattened.
(test-equal "lpr-flatten-list is flatten-tree"
  '("-x" "-y" "-z")
  (lpr-flatten-list '("-x" ("-y" "-z") #f)))

;; ------------------------------------------------------------------
;; `print-region-1' / `lpr-print-region' (`lpr.el:208', `:250')
;; ------------------------------------------------------------------

;; "Spooling...done:\nhello\nworld\n" - two lines, so the C's `pcase'
;; length arm is ":\n" and the printed text follows.
(test-equal "a two-line buffer spools with the lines's own text"
  "Spooling...done:\nhello\nworld\n"
  (with-lpr-buffer "hello\nworld\n"
    (lambda (b)
      (print-region-1 (point-min) (point-max) '() #f)
      captured)))

;; Measured: "Spooling...done: abc\n" - one line takes ": ".
(test-equal "a one-line buffer takes the colon-space arm"
  "Spooling...done: abc\n"
  (with-lpr-buffer "abc\n"
    (lambda (b)
      (print-region-1 (point-min) (point-max) '() #f)
      captured)))

;; The switches reach the program (`cat -n` numbers its lines) and the
;; echo message names them.
(test-equal "switches are passed to the printer and named in the message"
  "Spooling with options -n...done:\n     1\thello\n     2\tworld\n"
  (with-lpr-buffer "hello\nworld\n"
    (lambda (b)
      (print-region-1 (point-min) (point-max) '("-n") #f)
      captured)))

;; `tab-width' is the *buffer's* (`DEFVAR_PER_BUFFER'): a buffer with 4
;; untabifies to column 4 (`a   b'), and `print-region-1' writes that
;; width into the spool buffer before untabifying. With the default 8
;; the same text would come out `a\tb' untouched - a tab reaching
;; column 8 is "already at" a tab stop.
(test-equal "a buffer with tab-width 4 spools the tab expanded to it"
  "Spooling...done: a   b\n"
  (with-lpr-buffer "a\tb\n"
    (lambda (b)
      (set!buffer-tab-width b 4)
      (print-region-1 (point-min) (point-max) '() #f)
      captured)))

;; `user-error` *signals* rather than calling `message`, so the
;; assertion is on the condition. Measured on Emacs, the rendered text
;; is "Spooling...done" - the template with "" for the switch string,
;; "" for the 0-line arm and "" for the empty spool text. This tree's
;; one error type keeps the template and irritants (the command loop's
;; reporter renders them), so the check is on those.
(test-equal "a failing printer reports through user-error"
  (list "Spooling%s...done%s%s" '("" "" ""))
  (with-lpr-buffer "abc\n"
    (lambda (b)
      (parameterize ((lpr-command "false"))
        (guard (e (#t (list (error-object-message e)
                            (error-object-irritants e))))
          (print-region-1 (point-min) (point-max) '() #f))))))

;; PAGE-HEADERS with no `lpr-headers-switches` runs the page-header
;; program over a spool copy first; `cat -n` stands in for `pr' and
;; makes the step visible.
(test-equal "page headers run the header program over the spool"
  "Spooling...done:\n     1\thello\n     2\tworld\n"
  (with-lpr-buffer "hello\nworld\n"
    (lambda (b)
      (parameterize ((lpr-page-header-program "cat")
                     (lpr-page-header-switches '("-n")))
        (print-region-1 (point-min) (point-max) '() #t))
      captured)))

;; A *string* `lpr-headers-switches' is prepended to the switches
;; instead (`lpr.el:211'): no header program runs, and `-n' reaches
;; `cat' through SWITCHES - which the message names as always.
(test-equal "a string lpr-headers-switches joins the switch list"
  "Spooling with options -n...done:\n     1\thello\n     2\tworld\n"
  (with-lpr-buffer "hello\nworld\n"
    (lambda (b)
      (parameterize ((lpr-headers-switches "-n"))
        (print-region-1 (point-min) (point-max) '() #t))
      captured)))

;; ------------------------------------------------------------------
;; `print-region-new-buffer' (`lpr.el:292')
;; ------------------------------------------------------------------

;; The text is copied into " *spool temp*", which is made current, and
;; the answer is the copied range; called again inside the spool, the
;; range is returned as it stands.
(test-equal "the spool buffer gets the text and the new range"
  '(" *spool temp*" 1 4 "abc" 1 4 "abc")
  (with-lpr-buffer "abc"
    (lambda (b)
      (let ((coords (print-region-new-buffer 1 4)))
        (let ((first (list (buffer-name)
                           (car coords) (cdr coords)
                           (buffer-string))))
          (let ((again (print-region-new-buffer 1 4)))
            (append first
                    (list (car again) (cdr again) (buffer-string)))))))))

;; ------------------------------------------------------------------
;; `printify-region' (`lpr.el:302')
;; ------------------------------------------------------------------

;; Measured: control-A becomes `\^A', DEL becomes `\7f' and an ordinary
;; character is untouched.
(test-equal "controls and DEL become caret and hex forms"
  "x\\^Ay\\7fz\n"
  (with-lpr-buffer "x\x01y\x7fz\n"
    (lambda (b)
      (printify-region (point-min) (point-max))
      (buffer-string))))

;; Tab, linefeed, space, return and formfeed are excluded from the
;; class and stay as they are.
(test-equal "tab and newline are not printified"
  "a\tb\n"
  (with-lpr-buffer "a\tb\n"
    (lambda (b)
      (printify-region (point-min) (point-max))
      (buffer-string))))

(test-end "schemacs_editor_lpr")
