(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)

 ;; The debugger's decision and variables - `eval.c`'s.
 (only (schemacs eval)
       maybe-call-debugger *debugger* debug-on-error debug-on-quit
       debug-ignored-errors *inhibit-debugger*)
 ;; The tree's spelling of `signal_or_quit`'s debugger offer.
 (only (schemacs keyboard) with-debugger)
 (only (schemacs command) signal-quit quit-condition?)
 ;; The debugger - `debug.el`'s.
 (only (schemacs core debug)
       debug debugger-mode debugger-mode-map debugger-continue debugger-quit
       debugger-setup-buffer debugger--insert-header debugger-value)
 (only (schemacs keymap) %keymap-lookup)
 (only (schemacs character) kbd)
 (only (schemacs syntax) make-scan-error)
 (only (schemacs search) make-search-failed)
 ;; A temp buffer to fill, and the two accessors the mode is checked with.
 ;; `with-temp-buffer` is `subr.el`'s; the rest are `buffer.c`'s.
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs buffer) current-buffer buffer-read-only? mode-name
       *inhibit-read-only*)
 (only (schemacs editfns) buffer-string point char-after)
 (only (schemacs xdisp) *inhibit-redisplay*)
 (only (srfi srfi-13) string-contains))

;; debug.el's tests: what `maybe_call_debugger` decides, what the
;; command-loop hook does with the answer, and the `*Backtrace*' buffer's
;; header and mode.
;;
;; The full debugger - the recursive edit and its keys - needs a display
;; and is driven at a pty (`tools/pty-check.py`'s `debug-on-error`); what
;; is here is every decision that can be made without one.
;;
;; The stub `*debugger*` records the call and answers what `debug` would:
;; `'continue` after `c`, `'quit` after `q`. Emacs's debugger returns its
;; `debugger-value` and reports through control flow; the protocol is the
;; tree's and is documented in `(schemacs core debug)`.

(define (captured thunk)
  ;; The condition THUNK raises, without unwinding it into a string.
  (guard (e (else e)) (thunk)))

(define plain-error (captured (lambda () (error "Something went wrong"))))
(define scan-condition (captured (lambda () (raise (make-scan-error "bad" 1 2)))))
(define search-condition (captured (lambda () (raise (make-search-failed "zz")))))
(define quit-condition (captured (lambda () (signal-quit))))

(define (with-stub-debugger answer thunk)
  ;; Run THUNK with a debugger that records its calls and answers ANSWER.
  (let ((calls '()))
    (parameterize ((*debugger*
                    (lambda (kind condition)
                      (set! calls (cons (list kind condition) calls))
                      answer)))
      (let ((result (thunk)))
        (values result (reverse calls))))))

(test-begin "schemacs_editor_debug")

;;--------------------------------------------------------------
;; `maybe_call_debugger` - `eval.c:2217`
;;--------------------------------------------------------------

(test-equal "debug-on-error nil does not enter the debugger"
            '(#f ())
            (call-with-values
                (lambda ()
                  (parameterize ((debug-on-error #f))
                    (with-stub-debugger 'continue
                      (lambda () (maybe-call-debugger plain-error)))))
              list))

(test-equal "debug-on-error t enters the debugger with the condition"
            (list 'continue (list (list 'error plain-error)))
            (call-with-values
                (lambda ()
                  (parameterize ((debug-on-error #t))
                    (with-stub-debugger 'continue
                      (lambda () (maybe-call-debugger plain-error)))))
              list))

(test-equal "a list value enters only for its condition names"
            '(#f continue)
            (parameterize ((debug-on-error '(scan-error)))
              (with-stub-debugger 'continue
                (lambda ()
                  (list (maybe-call-debugger plain-error)
                        (maybe-call-debugger scan-condition))))))

;; Emacs's default `debug-ignored-errors` (`bindings.el:1042`) names
;; `end-of-buffer`; this tree raises that signal as the message those
;; names carry, and `%debug-conditions` maps it back. Without it a
;; `debug-on-error` user could not move with C-f at all.
(test-equal "debug-ignored-errors' names match the motion messages"
            '(#f #f)
            (parameterize ((debug-on-error #t)
                           (debug-ignored-errors
                            '(beginning-of-buffer end-of-buffer
                              buffer-read-only mark-inactive)))
              (list (maybe-call-debugger
                     (captured (lambda () (error "End of buffer"))))
                    (maybe-call-debugger
                     (captured (lambda () (error "Buffer is read-only")))))))

;; A symbol the default list names but this tree has no message for -
;; `user-error` is a plain `error` here (`DEPARTURES.md`, 2026-11-15) -
;; still enters the debugger, which is the named departure.
(test-equal "a condition name the tree cannot derive does not match"
            'continue
            (parameterize ((debug-on-error #t)
                           (debug-ignored-errors '(user-error)))
              (with-stub-debugger 'continue
                (lambda () (maybe-call-debugger plain-error)))))

(test-equal "a string element of debug-ignored-errors is a regexp on the message"
            '(#f #f)
            (parameterize ((debug-on-error #t)
                           (debug-ignored-errors '("read-only" "the mark")))
              (list (maybe-call-debugger
                     (captured (lambda () (error "Buffer is read-only"))))
                    (maybe-call-debugger
                     (captured (lambda () (error "The mark is not set now")))))))

;; `signal_quit_p`'s branch: a quit is `debug-on-quit`'s decision, not
;; `debug-on-error`'s.
(test-equal "a quit is debug-on-quit's decision alone"
            '(#f #f continue)
            (parameterize ((*debugger* (lambda args 'continue)))
              (list (parameterize ((debug-on-error #t) (debug-on-quit #f))
                      (maybe-call-debugger quit-condition))
                    (parameterize ((debug-on-error #f) (debug-on-quit #f))
                      (maybe-call-debugger quit-condition))
                    (parameterize ((debug-on-error #f) (debug-on-quit #t))
                      (maybe-call-debugger quit-condition)))))

(test-equal "inhibit-debugger suppresses every entry"
            #f
            (parameterize ((debug-on-error #t) (*inhibit-debugger* #t))
              (maybe-call-debugger plain-error)))

(test-equal "the debugger's quit answer is what the caller sees"
            'quit
            (parameterize ((debug-on-error #t))
              (with-stub-debugger 'quit
                (lambda () (maybe-call-debugger plain-error)))))

(test-equal "with no debugger loaded nothing is entered"
            #f
            (parameterize ((debug-on-error #t) (*debugger* #f))
              (maybe-call-debugger plain-error)))

;;--------------------------------------------------------------
;; `with-debugger` - `signal_or_quit`'s call and the re-raise - the
;; tree's spelling of `eval.c:2050`'s block.
;;--------------------------------------------------------------

(test-equal "a normal return is not an error"
            #f
            (with-debugger (lambda () 42)))

(test-equal "an unhandled error is re-raised into the caller's guard"
            'caught
            (parameterize ((debug-on-error #f))
              (guard (e (else 'caught))
                (with-debugger (lambda () (error "Boom"))))))

(test-equal "the debugger's continue lets the error go on"
            'caught
            (parameterize ((debug-on-error #t))
              (with-stub-debugger 'continue
                (lambda ()
                  (guard (e (else 'caught))
                    (with-debugger (lambda () (error "Boom"))))))))

(test-equal "the debugger's quit discards the error"
            #f
            (parameterize ((debug-on-error #t))
              (with-stub-debugger 'quit
                (lambda ()
                  (guard (e (else 'caught))
                    (with-debugger (lambda () (error "Boom"))))))))

;; "We can't return values to code which signaled an error, but we can
;; continue code which has signaled a quit" (`eval.c:2056`) - and the
;; continuable quit is then cancelled rather than reported.
(test-equal "a continued quit is cancelled"
            #f
            (parameterize ((debug-on-quit #t))
              (with-stub-debugger 'continue
                (lambda ()
                  (guard (e (else 'caught))
                    (with-debugger (lambda () (signal-quit))))))))

(test-equal "a quit that was not debugged is re-raised"
            'caught
            (parameterize ((debug-on-quit #f))
              (guard (e (else (if (quit-condition? e) 'caught 'wrong-condition)))
                (with-debugger (lambda () (signal-quit))))))

;;--------------------------------------------------------------
;; `debug` without entering - the redisplay guard and the duplicate check
;;--------------------------------------------------------------

(test-equal "debug does nothing while a redisplay is inhibited"
            debugger-value
            (parameterize ((*inhibit-redisplay* #t))
              (debug 'error plain-error)))

;;--------------------------------------------------------------
;; `*Backtrace*' - the header and the mode
;;--------------------------------------------------------------

(define (with-backtrace-buffer thunk)
  ;; `debugger-mode` makes the buffer read-only; `debug` fills it inside
  ;; `(let ((inhibit-read-only t)) ...)` (`debug.el`), which the helper
  ;; stands in for.
  (with-temp-buffer
    (debugger-mode)
    (parameterize ((*inhibit-read-only* #t))
      (thunk))))

(test-equal "an error's header is Emacs's, with the tree's word for Lisp"
            "Debugger entered--Scheme error: Something went wrong\n"
            (with-backtrace-buffer
              (lambda ()
                (debugger--insert-header (list 'error plain-error))
                (buffer-string))))

;; Emacs prints `(prin1-to-string args)` and its nil is "nil"; this
;; tree's empty rest list is `()` and the printer says so - the data
;; model showing through, as it does in M-: (`DEPARTURES.md`).
(test-equal "a user call's header is `Debugger entered: ` and the arguments"
            "Debugger entered: ()\n"
            (with-backtrace-buffer
              (lambda ()
                (debugger--insert-header '())
                (buffer-string))))

(test-equal "setup puts point after the header's colon and space"
            #\S
            (with-backtrace-buffer
              (lambda ()
                (debugger-setup-buffer (list 'error plain-error) #f)
                (char-after (point)))))

(test-equal "setup inserts the frames text when there is no stack"
            #t
            (with-backtrace-buffer
              (lambda ()
                (debugger-setup-buffer (list 'error plain-error) #f)
                (let ((text (buffer-string)))
                  (and (string-contains text "no stack captured")
                       #t)))))

(test-equal "the buffer's mode is Debugger and it is read-only"
            '(#t #t "Debugger")
            (with-backtrace-buffer
              (lambda ()
                (list (string=? (mode-name) "Debugger")
                      (buffer-read-only? (current-buffer))
                      (mode-name)))))

;; The mode's map is `special-mode-map`'s child, so `c` and `q` are its
;; own and a printing character is suppressed (`special-mode-map`'s
;; remap to `undefined`).
(test-equal "the debugger map binds c and q"
            '(#t #t)
            (list (eq? (%keymap-lookup debugger-mode-map (kbd "c"))
                       debugger-continue)
                  (eq? (%keymap-lookup debugger-mode-map (kbd "q"))
                       debugger-quit)))

(test-end "schemacs_editor_debug")
