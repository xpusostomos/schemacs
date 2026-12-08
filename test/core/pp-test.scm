;; Tests for `(schemacs core pp)': the whole of GNU Emacs's
;; `lisp/emacs-lisp/pp.el' - `pp-fill' (the default), `pp-28',
;; `pp-emacs-lisp-code', the `pp-29' dispatcher, `pp-to-string',
;; `pp-buffer', `pp' and the region readers.
;;
;; Every expectation is GNU Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' on the same data first - except the quoting
;; forms, whose Scheme reader symbols (`quasiquote', `unquote',
;; `syntax') differ from Elisp's and are checked by reading our own
;; output back.  The region-reading arm is pinned as SIGNALLING:
;; Emacs's `(ignore-error end-of-buffer ...)' never fires because
;; `read' signals `end-of-file' (measured, with and without a
;; narrowing), so `pp-emacs-lisp-code' over a region - and `pp-29'
;; with `pp-use-max-width' non-nil - raises there for every region,
;; and this port copies the loop that does it (see pp.scm's header).
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) most-positive-fixnum)
 (schemacs core pp)
 (schemacs buffer)
 (schemacs editfns)
 (schemacs progmodes elisp-mode)
 (schemacs subr)
 (schemacs custom)
 (schemacs symbol-props)
 (schemacs textprop)
 (schemacs textmodes fill)
 (schemacs lread))

;; `pp--max-width''s window arm needs a frame; every formatting
;; expectation was measured in a batch Emacs whose only frame is 80
;; columns wide, so the same number is used here - set after the
;; options group, whose first assertions read the defaults.

(define (with-lisp-buffer thunk)
  (with-temp-buffer
    (emacs-lisp-mode)
    (thunk)))

;;--------------------------------------------------------------------
;; The options
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_options")
(test-assert "pp-default-function starts as pp-fill"
             (eq? (pp-default-function) pp-fill))
(test-assert "pp-use-max-width starts nil" (not (pp-use-max-width)))
(test-assert "pp-max-width starts t" (eq? (pp-max-width) #t))
(test-assert "pp-max-width is customizable"
             (custom-variable-p 'pp-max-width))
(test-assert "pp-default-function is customizable"
             (custom-variable-p 'pp-default-function))
(test-assert "pp-use-max-width is customizable"
             (custom-variable-p 'pp-use-max-width))
(test-assert "pp-use-max-width is declared obsolete"
             (get 'pp-use-max-width 'byte-obsolete-variable))
;; `pp-escape-newlines' is carried for the interface; the printer has
;; no `print-escape-newlines' to bind (pp.scm's header).
(test-assert "pp-escape-newlines is customizable"
             (custom-variable-p 'pp-escape-newlines))
(test-end "schemacs_core_pp_options")

;; The formatting expectations were measured at 80 columns, the width
;; of a batch Emacs's only frame.
(pp-max-width 80)

;;--------------------------------------------------------------------
;; pp-to-string with the default printer (pp-fill)
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_to_string")
(test-equal "a defun that fits"
            "(define (foo x) (+ x 1))\n"
            (pp-to-string '(define (foo x) (+ x 1))))
(test-equal "plain data"
            "(1 2 3 (a b c) \"str\")\n"
            (pp-to-string '(1 2 3 (a b c) "str")))
(test-equal "a list too long for one line is folded at fill-column"
            (string-append
             "(a very-long-list (with several (nested elements that will need))\n"
             "   wrapping-because-it-is-longer-than-seventy-columns total)\n")
            (pp-to-string
             '(a very-long-list
                 (with several (nested elements that will need))
                 wrapping-because-it-is-longer-than-seventy-columns total)))
(test-equal "an alist of conses keeps its dots"
            "((key1 . value1) (key2 . value2) (key3 . \"three\"))\n"
            (pp-to-string '((key1 . value1)
                            (key2 . value2)
                            (key3 . "three"))))
(test-equal "an improper list"
            "(a (b . c) d)\n"
            (pp-to-string '(a (b . c) d)))
(test-equal "the shape transient.el persists"
            "(transient-values (magit-status-mode id \"x\") (magit-log-mode id \"y\"))\n"
            (pp-to-string '(transient-values
                            (magit-status-mode id "x")
                            (magit-log-mode id "y"))))
(test-equal "an if form"
            "(if (and (> x 0) (< y 10)) (message \"ok\") (message \"no\"))\n"
            (pp-to-string '(if (and (> x 0) (< y 10))
                               (message "ok")
                               (message "no"))))
(test-equal "a string"
            "\"x\"\n"
            (pp-to-string "x"))
;; The optional PP-FUNCTION overrides the default; through the
;; code printer a vector keeps Emacs's bracket spelling.
(test-equal "pp-to-string with pp-emacs-lisp-code"
            "(1 [2])\n"
            (pp-to-string '(1 #(2)) pp-emacs-lisp-code))
(test-end "schemacs_core_pp_to_string")

;;--------------------------------------------------------------------
;; pp-emacs-lisp-code, the object printer
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_emacs_lisp_code")
(test-equal "a defun"
            "(define (foo x) (+ x 1))\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code '(define (foo x) (+ x 1)))
                (buffer-string))))
(test-equal "a vector is brackets, as Emacs writes it"
            "(1 2 3 [4 5] \"s\")\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code '(1 2 3 #(4 5) "s"))
                (buffer-string))))
(test-equal "pp-max-width folds the line"
            "(a (b c) (d e) (f g)\n   (h i)\n   (j k))\n"
            (with-lisp-buffer
              (lambda ()
                (parameterize ((pp-max-width 20))
                  (pp-emacs-lisp-code '(a (b c) (d e) (f g) (h i) (j k))))
                (buffer-string))))
(test-equal "a progn body indents two"
            "(progn\n  (message \"a\")\n  (message \"b\"))\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code '(progn (message "a") (message "b")))
                (buffer-string))))
(test-equal "quote prints as a quote"
            "'a\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code '(quote a))
                (buffer-string))))
(test-equal "a symbol"
            "a\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code 'a)
                (buffer-string))))
(test-equal "an integer in the character range prints as a character"
            "?a\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code 97)
                (buffer-string))))
(test-equal "a string's newline is escaped"
            "\"a\\nb\"\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code "a\nb")
                (buffer-string))))
;; The Scheme reader's quoting symbols (the departure pp.scm's header
;; names), checked by reading the output back rather than against
;; Emacs's different symbols.
(test-equal "quasiquote prints as the backquote abbreviations"
            "`(a ,b)\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code '(quasiquote (a (unquote b))))
                (buffer-string))))
(test-assert "quasiquote output reads back to the same form"
             (equal? '(quasiquote (a (unquote b)))
                     (car (read-from-string
                           (with-lisp-buffer
                             (lambda ()
                               (pp-emacs-lisp-code
                                '(quasiquote (a (unquote b))))
                               (buffer-string)))))))
(test-equal "syntax prints as #'"
            "#'foo\n"
            (with-lisp-buffer
              (lambda ()
                (pp-emacs-lisp-code '(syntax foo))
                (buffer-string))))
(test-assert "syntax output reads back to the same form"
             (equal? '(syntax foo)
                     (car (read-from-string
                           (with-lisp-buffer
                             (lambda ()
                               (pp-emacs-lisp-code '(syntax foo))
                               (buffer-string)))))))
;; The region arm signals, exactly as Emacs does (header and suite
;; header): the C's `ignore-error end-of-buffer' cannot catch the
;; `end-of-file' that `read' signals.
(test-assert "pp-emacs-lisp-code over a region signals, as in Emacs"
             (guard (e (#t #t))
               (with-lisp-buffer
                 (lambda ()
                   (insert "(a b)")
                   (pp-emacs-lisp-code (point-min) (point-max))))
               #f))
(test-assert "pp-29 with pp-use-max-width over a region signals too"
             (guard (e (#t #t))
               (with-lisp-buffer
                 (lambda ()
                   (insert "(a b)")
                   (parameterize ((pp-use-max-width #t))
                     (pp-29 (point-min) (point-max)))))
               #f))
(test-end "schemacs_core_pp_emacs_lisp_code")

;;--------------------------------------------------------------------
;; The region printers that work: pp-28 and pp-29's default arm
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_region")
(test-equal "pp-28 moves the subforms to their own lines"
            "(a\n (b c)\n (d e))\n"
            (with-lisp-buffer
              (lambda ()
                (insert "(a\n(b c)\n(d e))")
                (pp-28 (point-min) (point-max))
                (buffer-string))))
(test-equal "pp-29 prints through pp-28 while pp-use-max-width is nil"
            "(a\n (b c)\n (d e))\n"
            (with-lisp-buffer
              (lambda ()
                (insert "(a\n(b c)\n(d e))")
                (pp-29 (point-min) (point-max))
                (buffer-string))))
(test-end "schemacs_core_pp_region")

;;--------------------------------------------------------------------
;; pp-buffer and pp
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_buffer_and_pp")
(test-equal "pp-buffer leaves an already formatted defun alone"
            "(defun foo (x)\n(+ x 1))\n"
            (with-lisp-buffer
              (lambda ()
                (insert "(defun foo (x)\n(+ x 1))\n")
                (pp-buffer)
                (buffer-string))))
(test-equal "pp into the current buffer"
            "(1 2 3)\n"
            (with-temp-buffer
              (pp '(1 2 3) (current-buffer))
              (buffer-string)))
(test-equal "pp into another buffer"
            "(1 2)\n"
            (with-temp-buffer
              (let ((other (current-buffer)))
                (with-temp-buffer
                  (pp '(1 2) other)
                  (with-current-buffer other (buffer-string))))))
(test-equal "pp into a Lisp-syntax current buffer takes the direct path"
            "(1 2)\n"
            (with-lisp-buffer
              (lambda ()
                (pp '(1 2) (current-buffer))
                (buffer-string))))
(test-end "schemacs_core_pp_buffer_and_pp")

;;--------------------------------------------------------------------
;; pp-fill called with a single object
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_fill")
(test-equal "one-argument pp-fill prints and folds at fill-column"
            (string-append
             "(alpha beta gamma delta\n"
             "       epsilon zeta eta theta\n"
             "       iota kappa)")
            (with-lisp-buffer
              (lambda ()
                (parameterize ((*fill-column-override* 30))
                  (pp-fill '(alpha beta gamma delta epsilon zeta
                                   eta theta iota kappa)))
                (buffer-string))))
(test-end "schemacs_core_pp_fill")

;;--------------------------------------------------------------------
;; pp-insert-short-sexp
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_insert_short_sexp")
(test-equal "a short value is inserted as text"
            "(1 2)"
            (with-lisp-buffer
              (lambda ()
                (pp-insert-short-sexp '(1 2) 80)
                (buffer-string))))
(test-equal "a value wider than WIDTH becomes a [Show] button"
            "[Show]"
            (with-lisp-buffer
              (lambda ()
                (pp-insert-short-sexp '(1 2 3 4 5 6) 3)
                (buffer-string))))
(test-equal "the button's help-echo"
            "mouse-2, RET: pretty print value in another buffer"
            (with-lisp-buffer
              (lambda ()
                (pp-insert-short-sexp '(1 2 3 4 5 6) 3)
                (get-text-property 1 'help-echo))))
(test-assert "the button follows the link"
             (with-lisp-buffer
               (lambda ()
                 (pp-insert-short-sexp '(1 2 3 4 5 6) 3)
                 (get-text-property 1 'follow-link))))
(test-equal "the button's category"
            'default-button
            (with-lisp-buffer
              (lambda ()
                (pp-insert-short-sexp '(1 2 3 4 5 6) 3)
                (get-text-property 1 'category))))
(test-assert "the button property is there"
             (with-lisp-buffer
               (lambda ()
                 (pp-insert-short-sexp '(1 2 3 4 5 6) 3)
                 (get-text-property 1 'button))))
(test-end "schemacs_core_pp_insert_short_sexp")

;;--------------------------------------------------------------------
;; pp-last-sexp
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_last_sexp")
(test-equal "reads the sexp before point"
            '(foo bar)
            (with-lisp-buffer
              (lambda ()
                (insert "(foo bar)")
                (pp-last-sexp))))
(test-equal "skips back over a preceding line comment"
            '(c d)
            (with-lisp-buffer
              (lambda ()
                (insert "(a b)\n;; comment\n(c d)")
                (pp-last-sexp))))
(test-end "schemacs_core_pp_last_sexp")

;;--------------------------------------------------------------------
;; pp--max-width
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_max_width")
(test-equal "a number is its own width"
            37
            (parameterize ((pp-max-width 37))
              (pp--max-width)))
(test-equal "nil means no limit"
            most-positive-fixnum
            (parameterize ((pp-max-width #f))
              (pp--max-width)))
(test-assert "a non-number, non-t, non-nil value signals"
             (guard (e (#t #t))
               (parameterize ((pp-max-width 'wide))
                 (pp--max-width))
               #f))
(test-end "schemacs_core_pp_max_width")

;;--------------------------------------------------------------------
;; The quoting table and pp--quoted-or-unquoted-form-p
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_quoting")
(test-equal "quote's abbreviation" "'"
            (cdr (assq 'quote pp--quoting-syntaxes)))
(test-equal "quasiquote's abbreviation" "`"
            (cdr (assq 'quasiquote pp--quoting-syntaxes)))
(test-equal "unquote's abbreviation" ","
            (cdr (assq 'unquote pp--quoting-syntaxes)))
(test-equal "unquote-splicing's abbreviation" ",@"
            (cdr (assq 'unquote-splicing pp--quoting-syntaxes)))
(test-assert "a one-element quote form is a quoted form"
             (pp--quoted-or-unquoted-form-p '(quote x)))
(test-assert "a two-element form is not"
             (not (pp--quoted-or-unquoted-form-p '(a b))))
(test-assert "an unquoted list of a quote symbol is not"
             (not (pp--quoted-or-unquoted-form-p '(quote x y))))
(test-end "schemacs_core_pp_quoting")

;;--------------------------------------------------------------------
;; The macroexpand commands name their gap
;;--------------------------------------------------------------------

(test-begin "schemacs_core_pp_macroexpand")
(test-assert "pp-macroexpand-expression signals (macroexpand-1 is not carried)"
             (guard (e (#t #t))
               (pp-macroexpand-expression '(+ 1 2))
               #f))
(test-assert "pp-macroexpand-last-sexp's arg arm signals too"
             (guard (e (#t #t))
               (with-lisp-buffer
                 (lambda ()
                   (insert "(when #t 1)")
                   (pp-macroexpand-last-sexp #t)))
               #f))
(test-end "schemacs_core_pp_macroexpand")
