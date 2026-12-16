(define-library (schemacs eshell em-extpipe)
  ;; GNU Emacs's `lisp/eshell/em-extpipe.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `cl-flet` is `letrec` (the local `findbeg1` is recursive),
  ;;     `cl-list*` is written out with `cons`, and the two `cl-loop`
  ;;     forms are named `let`s (cl-loop is not ported).
  ;;   * `eshell-extpipe--or-with-catch` is a `syntax-rules` macro over
  ;;     a small `catch` helper rather than `cl-with-gensyms` + `cl-loop`.
  ;;   * Emacs's `eshell-virtual-targets` is this tree's starred
  ;;     parameter `*eshell-virtual-targets*`; the special-characters
  ;;     option is read through its accessor pair.
  ;;   * `with-connection-local-variables` expands to its body (no
  ;;     connection profiles here), as in `files-x.scm`.
  ;;   * Markers are not used in this file; `delete-char` is the tree's
  ;;     command with its count (KILLFLAG not carried, as elsewhere).

  (import
    (scheme base)
    (only (guile) catch throw set-car! set-cdr! while)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs files-x) with-connection-local-variables)
    (only (schemacs callproc) shell-file-name shell-command-switch)
    (only (schemacs editfns)
          point point-min point-max goto-char eobp insert save-excursion
          buffer-substring-no-properties buffer-string)
    (only (schemacs search)
          re-search-forward looking-at looking-back
          match-beginning match-end match-string save-match-data)
    (only (schemacs cmds) forward-char delete-char)
    (only (schemacs subr) with-temp-buffer string-trim ignore add-hook)
    (only (schemacs syntax) skip-syntax-forward)
    (only (schemacs eshell esh-arg)
          eshell-parse-argument-hook
          eshell-special-chars-outside-quoting
          set!eshell-special-chars-outside-quoting
          *eshell-current-argument* *eshell-current-quoted*
          *eshell-current-argument-plain*
          eshell-parse-backslash eshell-parse-double-quote
          eshell-parse-literal-quote eshell-finish-arg)
    (only (schemacs eshell esh-cmd)
          eshell-parse-lisp-argument eshell-pre-rewrite-command-hook)
    (only (schemacs eshell esh-io) *eshell-virtual-targets*)
    (only (schemacs eshell esh-util) eshell-find-delimiter))

  (export
   eshell-extpipe-initialize
   eshell-extpipe--or-with-catch
   eshell-parse-external-pipeline
   eshell-rewrite-external-pipeline
   eshell-external-pipeline)

  (begin

    (defgroup eshell-extpipe ()
      "Native shell pipelines.

This module lets you construct pipelines that use your operating
system's shell instead of Eshell's own pipelining support.  This
is especially relevant when executing commands on a remote
machine using Eshell's Tramp integration: using the remote
shell's pipelining avoids copying the data which will flow
through the pipeline to local Emacs buffers and then right back
again."
      :tag "External pipelines"
      :group 'eshell-module)

    (define (%eshell-extpipe-catch-one thunk)
      (catch 'eshell-incomplete
        thunk
        (lambda (key . vals) #f)))

    ;; Evaluate DISJUNCTS like `or' but catch `eshell-incomplete'.  If
    ;; `eshell-incomplete' is thrown during the evaluation of a disjunct,
    ;; that disjunct yields nil.
    (define-syntax eshell-extpipe--or-with-catch
      (syntax-rules ()
        ((_ disjunct)
         (%eshell-extpipe-catch-one (lambda () disjunct)))
        ((_ disjunct rest ...)
         (let ((result (%eshell-extpipe-catch-one
                        (lambda () disjunct))))
           (if result
               result
               (eshell-extpipe--or-with-catch rest ...))))))

    (define (eshell-extpipe-initialize) ;Called from `eshell-mode' via intern-soft!
      "Initialize external pipelines support."
      (set!eshell-special-chars-outside-quoting
       (append (eshell-special-chars-outside-quoting) (list #\*)))
      (add-hook eshell-parse-argument-hook
                eshell-parse-external-pipeline -20 #t)
      (add-hook eshell-pre-rewrite-command-hook
                eshell-rewrite-external-pipeline -20 #t))

    (define (eshell-parse-external-pipeline)
      "Parse a pipeline intended for execution by the external shell.

A sequence of arguments is rewritten to use the operating system
shell when it contains `*|', `*<' or `*>', where the asterisk is
preceded by whitespace or located at the start of input.

The command extends to the next `|' character which is not
preceded by an unescaped asterisk following whitespace, or the
end of input, except that any Eshell-specific output redirections
occurring at the end are excluded.  Any other `<' or `>'
appearing before the end of the command are treated as though
preceded by (whitespace and) an asterisk.

For example,

    foo <bar *| baz >#<buffer quux>

is equivalent to

    sh -c \"foo <bar | baz\" >#<buffer quux>

when `shell-file-name' is `sh' and `shell-command-switch' is
`-c', but in

    foo >#<buffer quux> *| baz

and

    foo *| baz >#<buffer quux> --some-argument

the Eshell-specific redirect will be passed on to the operating
system shell, probably leading to undesired results.

This function must appear early in `eshell-parse-argument-hook'
to ensure that operating system shell syntax is not interpreted
as though it were Eshell syntax."
      ;; Our goal is to wrap the external command to protect it from the
      ;; other members of `eshell-parse-argument-hook'.  We must avoid
      ;; misinterpreting a quoted `*|', `*<' or `*>' as indicating an
      ;; external pipeline, hence the structure of the loop in `findbeg1'.
      (if (*eshell-current-argument-plain*)
          #f
          (letrec
              ((findbeg1
                (lambda (pat . rest)
                  (let* ((go (and (pair? rest) (car rest)))
                         (bound (or (and (pair? rest) (pair? (cdr rest))
                                         (cadr rest))
                                    (point-max)))
                         (start (point))
                         (result
                          (catch 'found
                            (lambda ()
                              (while (> bound (point))
                                (let* ((found
                                        (save-excursion
                                          (re-search-forward
                                           "\\(?:#?'\\|\"\\|\\\\\\)" bound #t)))
                                       (next (or (and found (match-beginning 0))
                                                 bound)))
                                  (if (re-search-forward pat next #t)
                                      (throw 'found (match-beginning 1))
                                      (begin
                                        (goto-char next)
                                        (while
                                            (eshell-extpipe--or-with-catch
                                             (eshell-parse-lisp-argument)
                                             (eshell-parse-backslash)
                                             (eshell-parse-double-quote)
                                             (eshell-parse-literal-quote))
                                          ;; Guard against an infinite loop if
                                          ;; none of the parsers moved us forward.
                                          (unless (or (> (point) next) (eobp))
                                            (forward-char 1))))))))
                            (lambda (key value) value))))
                    (goto-char (if (and result go) (match-end 0) start))
                    result))))
            (if (or (*eshell-current-argument*) (*eshell-current-quoted*))
                #f
                (let ((beg (point)) (end #f)
                      (next-marked
                       (findbeg1 "\\(?:\\=\\|\\s-\\)\\(\\*[|<>]\\)"))
                      (next-unmarked
                       (or (findbeg1 "\\(?:\\=\\|[^*]\\|\\S-\\*\\)\\(|\\)")
                           (point-max))))
                  (if (and next-marked (> next-unmarked next-marked)
                           (or (> next-marked (point))
                               (looking-back "\\`\\|\\s-" #f)))
                      (begin
                        ;; Skip to the final segment of the external pipeline.
                        (while (findbeg1 "\\(?:\\=\\|\\s-\\)\\(\\*|\\)" #t))
                        ;; Find output redirections.
                        (while (findbeg1
                                "\\([0-9]?>+&?[0-9]?\\s-*\\S-\\)"
                                #t next-unmarked)
                          ;; Is the output redirection Eshell-specific?  We have
                          ;; our own logic, rather than calling
                          ;; `eshell-parse-argument', to avoid specifying here
                          ;; all the possible cars of parsed special references
                          ;; -- `get-buffer-create' etc.
                          (forward-char -1)
                          (let ((this-end
                                 (save-match-data
                                   (cond ((looking-at "#<")
                                          (forward-char 1)
                                          (+ 1 (eshell-find-delimiter #\< #\>)))
                                         ((and (looking-at "/\\S-+")
                                               (assoc (match-string 0)
                                                      (*eshell-virtual-targets*)))
                                          (match-end 0))
                                         (else #f)))))
                            (cond ((and this-end end)
                                   (goto-char this-end))
                                  (this-end
                                   (goto-char this-end)
                                   (set! end (match-beginning 0)))
                                  (else
                                   (set! end #f)))))
                        ;; We've moved past all Eshell-specific output
                        ;; redirections we could find.  If there is only
                        ;; whitespace left, then `end' is right before
                        ;; redirections we should exclude; otherwise, we must
                        ;; include everything.
                        (unless (and end
                                     (skip-syntax-forward " " next-unmarked)
                                     (= next-unmarked (point)))
                          (set! end next-unmarked))
                        (let ((cmd (string-trim
                                    (buffer-substring-no-properties beg end))))
                          (goto-char end)
                          ;; We must now drop the asterisks, unless
                          ;; quoted/escaped.
                          (with-temp-buffer
                            (insert cmd)
                            (goto-char (point-min))
                            (let loop ()
                              (let ((next
                                     (findbeg1
                                      "\\(?:\\=\\|\\s-\\)\\(\\*[|<>]\\)" #t)))
                                (when next
                                  (forward-char -2)
                                  (delete-char 1)
                                  (loop))))
                            (eshell-finish-arg
                             (list 'eshell-external-pipeline
                                   (buffer-string))))))
                      #f))))))

    (define (eshell-rewrite-external-pipeline terms)
      "Rewrite an external pipeline in TERMS as parsed by
`eshell-parse-external-pipeline', which see."
      (while (pair? terms)
        (when (and (pair? (car terms))
                   (eq? (car (car terms)) 'eshell-external-pipeline))
          (with-connection-local-variables
            (set-cdr! terms
                      (cons shell-command-switch
                            (cons (car (cdr (car terms))) (cdr terms))))
            (set-car! terms shell-file-name)))
        (set! terms (cdr terms))))

    (define (eshell-external-pipeline . _args)
      "Stub to generate an error if a pipeline is not rewritten."
      (error "Unhandled external pipeline in input text"))))
