;; Tests for `(schemacs external magit magit-process)' - the options,
;; the process section and buffer, the synchronous runners, the command
;; formatting, the prompt matching, the error summaries and the log
;; truncation.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 (the
;; same sources the port is taken from) on the same repository, except
;; the shapes: `#t`/`#f`, `()` for nil.
;;
;; The synchronous runners really run git: the library installs its own
;; `magit-process-git' / `magit-call-git' as the seams at load. The
;; option `magit-save-repository-buffers' is bound off because its hook
;; walks the frames, and a batch run has none.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) last-pair string-prefix?)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (srfi srfi-13) string-contains)
 (rename (only (schemacs external magit magit-git)
               *magit-process-popup-time* *magit-process-error-message-regexps*)
         (*magit-process-popup-time* %git-popup-time)
         (*magit-process-error-message-regexps* %git-error-regexps))
 (only (schemacs external magit magit-process)
       *magit-process-popup-time* *magit-process-log-max*
       *magit-process-error-message-regexps*
       *magit-process-apply-ansi-colors* *magit-process-timestamp-format*
       *magit-process-display-mode-line-error*
       *magit-process-error-tooltip-max-lines*
       *magit-process-password-prompt-regexps*
       *magit-process-username-prompt-regexps*
       *magit-process-yes-or-no-prompt-regexp*
       magit-process-mode magit-process-mode-map
       magit-call-git magit-git magit-call-process magit-process-git
       magit-run-git magit-run-git-with-input
       magit-run-git-async magit-run-git-with-editor magit-run-git-sequencer
       magit-start-git magit-start-process magit-parse-git-async
       magit-process-filter magit-maybe-start-credential-cache-daemon
       magit-process-git-credential-manager-core
       *magit-credential-cache-daemon-socket* *magit-credential-hook*
       magit-process-buffer magit-process-insert-section
       magit-process-format-arguments magit-process-truncate-log
       magit-process-match-prompt magit-process-error-summary
       magit-process-error-tooltip magit-process-environment
       magit-process-finish magit-process-finish-section
       *with-editor*-function* *with-editor-set-process-filter-function*
       *with-editor-emacsclient-executable*)
 (only (schemacs external magit magit-mode)
       *magit-save-repository-buffers*)
 (only (schemacs external magit magit-git)
       *magit-with-editor-function* magit-with-editor magit-rev-parse)
 (rename (only (schemacs external with-editor with-editor)
               *with-editor-emacsclient-executable*)
         (*with-editor-emacsclient-executable* with-editor-exe))
 (rename (only (schemacs env) getenv) (getenv env-getenv))
 (only (schemacs external magit magit-section)
       magit-root-section magit--section-type-alist)
 (only (schemacs external magit magit-git)
       magit-git-environment magit-process-git-arguments)
 (only (schemacs core eieio) oref)
 (only (schemacs callproc) call-process)
 (only (schemacs process) accept-process-output process-status
       process-exit-status process-buffer process-get)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs files) make-temp-file kill-buffer)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer major-mode bufferp
       set-buffer-modified-p set!buffer-default-directory buffer-name
       with-current-buffer get-buffer-create)
 (only (schemacs editfns) insert buffer-string)
 (only (schemacs fns) substring-no-properties)
 (only (schemacs core subr-x) string-join)
 (only (schemacs keymap) lookup-key)
 (only (schemacs search) string-match)
 (only (schemacs subr) kbd))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(define (make-repo tag)
  (let ((dir (string-append (make-temp-file tag #t) "/")))
    (parameterize ((*current-buffer* (allocate-buffer)))
      (set!buffer-default-directory (*current-buffer*) dir)
      (sh "-c" "init.defaultBranch=main" "init" "-q")
      (call-with-output-file (string-append dir "file.txt")
        (lambda (out) (display "one\n" out)))
      (sh "add" "file.txt")
      (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
          "commit" "-qm" "one"))
    dir))

;; One repository per group, so each group has its own process buffer
;; (its name is the toplevel's).
(define %sync (make-repo "magit-process-sync"))
(define %fail (make-repo "magit-process-fail"))
(define %input (make-repo "magit-process-input"))
(define %trunc (make-repo "magit-process-trunc"))
(define %async (make-repo "magit-process-async"))

;; The real `*magit-with-editor-function*' is with-editor's runtime, and
;; stubbing it keeps this suite from starting a server and waiting on an
;; editor; a pass-through stands in for it (the seam exists for exactly
;; this).
(define (with-editor-stub envvar thunk) (thunk))

(define (in-repo repo thunk)
  (parameterize ((*current-buffer* (allocate-buffer))
                 (*magit-save-repository-buffers* #f)
                 (*magit-with-editor-function* with-editor-stub))
    (set!buffer-default-directory (*current-buffer*) repo)
    (thunk)))

(define (last-process-section buffer)
  (with-current-buffer buffer
    (car (last-pair (oref (magit-root-section) children)))))

(test-begin "schemacs_external_magit_process")

;;----------------------------------------------------------------------
;; The options - Emacs answers (-1 32 nil nil)
;;----------------------------------------------------------------------
(test-equal "the popup delay is -1 (never)"
  -1 (*magit-process-popup-time*))
(test-equal "the log keeps 32 sections"
  32 (*magit-process-log-max*))
(test-equal "Ansi colours are off by default"
  #f (*magit-process-apply-ansi-colors*))
(test-equal "there is no timestamp by default"
  #f (*magit-process-timestamp-format*))
(test-equal "the mode-line error is on by default"
  #t (*magit-process-display-mode-line-error*))
(test-equal "the tooltip shows 20 lines"
  20 (*magit-process-error-tooltip-max-lines*))
(test-assert "the log size is a Custom variable"
             (custom-variable-p '*magit-process-log-max*))
(test-assert "the popup delay is a Custom variable"
             (custom-variable-p '*magit-process-popup-time*))

;;----------------------------------------------------------------------
;; The process section type and the mode
;;----------------------------------------------------------------------
(test-assert "the process section class is registered"
             (pair? (assq 'process magit--section-type-alist)))
(test-equal "q buries the buffer"
  'magit-mode-bury-buffer (lookup-key magit-process-mode-map (kbd "q")))

;;----------------------------------------------------------------------
;; Command formatting - Emacs: "git … status --short"
;;----------------------------------------------------------------------
(test-equal "the global arguments are elided"
  "git … status --short"
  (substring-no-properties
   (magit-process-format-arguments
    "git" (magit-process-git-arguments '("status" "--short")))))
(test-equal "a non-git program is quoted argument by argument"
  "cat a\\ b"
  (substring-no-properties (magit-process-format-arguments "cat" '("a b"))))

;;----------------------------------------------------------------------
;; Prompt matching - Emacs: matched text with ": " appended when needed
;;----------------------------------------------------------------------
(test-equal "a prompt already ending in ': ' is used as is"
  "Password: " (magit-process-match-prompt '("Password: ") "Password: x"))
(test-equal "a prompt ending in ':' gains a space"
  "Passphrase: " (magit-process-match-prompt '("Passphrase") "Passphrase: x"))
(test-equal "a prompt with neither gains ': '"
  "Token: " (magit-process-match-prompt '("Token") "Token x"))
(test-equal "no match answers nil"
  #f (magit-process-match-prompt '("Password: ") "nope"))
(test-assert "the password regexps list is non-empty"
             (pair? (*magit-process-password-prompt-regexps*)))
(test-assert "the username regexps list is non-empty"
             (pair? (*magit-process-username-prompt-regexps*)))
(test-assert "the yes-or-no regexp matches git's question"
             (string-match (*magit-process-yes-or-no-prompt-regexp*)
                           "Are you sure you want to continue connecting (yes/no/[fingerprint])? "))

;;----------------------------------------------------------------------
;; A synchronous call: exit 0, the section and the buffer text
;;----------------------------------------------------------------------
(let ((buffer #f)
      (status #f))
  (in-repo %sync
           (lambda ()
             (set! status (magit-call-git "status" "--short"))
             (set! buffer (magit-process-buffer #t))))
  (test-equal "a successful call answers 0" 0 status)
  (test-equal "the process buffer records the command and its exit code"
    "  0 git … status --short\n\n"
    (with-current-buffer buffer (substring-no-properties (buffer-string))))
  (test-equal "the section is a process"
    'process (oref (last-process-section buffer) type))
  (test-equal "a synchronous section has no process object"
    #f (oref (last-process-section buffer) process))
  (test-equal "the process buffer is in magit-process-mode"
    'magit-process-mode (with-current-buffer buffer (major-mode)))
  (with-current-buffer buffer (set-buffer-modified-p #f))
  (kill-buffer buffer))

;;----------------------------------------------------------------------
;; A failing call: exit 128 and the measured error text
;;----------------------------------------------------------------------
(let ((buffer #f)
      (status #f))
  (in-repo %fail
           (lambda ()
             (set! status (magit-call-git "rev-parse" "nope"))
             (set! buffer (magit-process-buffer #t))))
  (test-equal "a failing call answers 128" 128 status)
  (test-assert "the buffer starts with the failed command's heading"
               (with-current-buffer buffer
                 (string-prefix? "128 git … rev-parse nope\n"
                                 (substring-no-properties (buffer-string)))))
  (test-equal "the error summary is the first fatal line, without 'fatal: '"
    "ambiguous argument 'nope': unknown revision or path not in the working tree."
    (with-current-buffer buffer
      (magit-process-error-summary buffer (last-process-section buffer))))
  (test-equal "the tooltip is the three-line message"
    (string-join
     (list "fatal: ambiguous argument 'nope': unknown revision or path not in the working tree."
           "Use '--' to separate paths from revisions, like this:"
           "'git <command> [<revision>...] -- [<file>...]'"
           "nope")
     "\n")
    (with-current-buffer buffer
      (substring-no-properties
       (magit-process-error-tooltip buffer (last-process-section buffer)))))
  (with-current-buffer buffer (set-buffer-modified-p #f))
  (kill-buffer buffer))

;; `magit-git' is the raising variant (Emacs binds
;; `magit-process-raise-error' t around it).
(in-repo %fail
         (lambda ()
           (test-equal "magit-git signals on a failing command"
             'raised
             (guard (ex (else 'raised))
               (magit-git "rev-parse" "nope")
               'not-raised))))

;;----------------------------------------------------------------------
;; A non-git program - Emacs magit-call-process: "  0 true\n\n"
;;----------------------------------------------------------------------
(let ((buffer #f)
      (status #f))
  (in-repo %sync
           (lambda ()
             (set! status (magit-call-process "true"))
             (set! buffer (magit-process-buffer #t))))
  (test-equal "magit-call-process answers the exit code" 0 status)
  (test-assert "the process buffer records the program"
               (with-current-buffer buffer
                 (string-prefix? "  0 true \n" (substring-no-properties
                                               (buffer-string)))))
  (with-current-buffer buffer (set-buffer-modified-p #f))
  (kill-buffer buffer))

;;----------------------------------------------------------------------
;; Input from the current buffer - Emacs: "  0 git … hash-object --stdin"
;; plus the hash of "hello\n"
;;----------------------------------------------------------------------
(in-repo %input
         (lambda ()
           (let ((buffer (get-buffer-create "*magit-process-input*"))
                 (status #f))
             (with-current-buffer buffer
               (insert "hello\n")
               (set! status (magit-run-git-with-input "hash-object" "--stdin")))
             (test-equal "run-git-with-input answers 0" 0 status)
             (let ((proc (magit-process-buffer #t)))
               (test-equal "the buffer's text was git's input"
                 (string-append
                  "  0 git … hash-object --stdin\n"
                  "ce013625030ba8dba906f756967f9e9ca394464a\n\n\n")
                 (with-current-buffer proc
                   (substring-no-properties (buffer-string))))
               (with-current-buffer proc (set-buffer-modified-p #f))
               (kill-buffer proc))
             (with-current-buffer buffer (set-buffer-modified-p #f))
             (kill-buffer buffer))))

;;----------------------------------------------------------------------
;; The environment: `magit-git-environment' first
;;----------------------------------------------------------------------
(in-repo %sync
         (lambda ()
           (let ((env (magit-process-environment)))
             (test-assert "the environment is a list of strings"
                          (and (pair? env)
                               (string? (car env))))
             (test-equal "magit-git-environment comes first"
               (car magit-git-environment) (car env)))))

;;----------------------------------------------------------------------
;; Log truncation: with a limit of 2, four calls leave one section
;; (Emacs 31.1's own answer; the text of the removed sections stays,
;; as it does there)
;;----------------------------------------------------------------------
(in-repo %trunc
         (lambda ()
           (parameterize ((*magit-process-log-max* 2))
             (do ((i 0 (+ i 1))) ((= i 4)) (magit-call-git "status" "--short"))
             (let ((buffer (magit-process-buffer #t)))
               (test-equal "four calls at a limit of two leave one section"
                 1 (with-current-buffer buffer
                     (length (oref (magit-root-section) children))))
               (test-assert "the buffer's first line is still the first command"
                            (with-current-buffer buffer
                              (string-prefix? "  0 git … status --short\n"
                                              (substring-no-properties
                                               (buffer-string)))))
               (with-current-buffer buffer (set-buffer-modified-p #f))
               (kill-buffer buffer)))))

;;----------------------------------------------------------------------
;; The asynchronous runners. Emacs 31.1 with Magit 4.7.2 answers the
;; same buffer text for each: the section rewritten to the exit code
;; and the command's output below it.
;;----------------------------------------------------------------------
(define (wait-for-process process)
  (let loop ((i 0))
    (accept-process-output process 0.02)
    (if (and (< i 500) (eq? (process-status process) 'run))
        (loop (+ i 1))
        (process-status process))))

(let ((buffer #f)
      (status #f))
  (in-repo %async
           (lambda ()
             (let ((p (magit-run-git-async "status" "--short")))
               (set! status (wait-for-process p))
               (set! buffer (magit-process-buffer #t)))))
  (test-equal "an asynchronous git run finishes" 'exit status)
  (test-equal "the asynchronous process buffer is Emacs's"
    "  0 git … status --short\n\n"
    (with-current-buffer buffer (substring-no-properties (buffer-string))))
  (with-current-buffer buffer (set-buffer-modified-p #f))
  (kill-buffer buffer))

(let ((status #f))
  (in-repo %async
           (lambda ()
             (set! status (wait-for-process
                           (magit-run-git-with-editor "status" "--short")))))
  (test-equal "the editor variant runs (with the with-editor stub)"
    'exit status))

(let ((status #f))
  (in-repo %async
           (lambda ()
             (set! status (wait-for-process
                           (magit-run-git-sequencer "status" "--short")))))
  (test-equal "the sequencer variant runs" 'exit status))

;; INPUT with `magit-start-git': the hash of "hello\n".
(in-repo %async
         (lambda ()
           (let ((in (get-buffer-create "*magit-process-async-in*"))
                 (status #f))
             (with-current-buffer in
               (insert "hello\n")
               (set! status (wait-for-process
                             (magit-start-git in "hash-object" "--stdin"))))
             (test-equal "magit-start-git answers the exit status" 'exit status)
             (let ((proc (magit-process-buffer #t)))
               (test-assert "the hash is in the process buffer"
                            (with-current-buffer proc
                              (string-contains (substring-no-properties
                                                (buffer-string))
                                               "ce013625030ba8dba906f756967f9e9ca394464a")))
               (with-current-buffer proc (set-buffer-modified-p #f))
               (kill-buffer proc))
             (with-current-buffer in (set-buffer-modified-p #f))
             (kill-buffer in))))

;; The filter's carriage-return rule: everything before the last ^M in
;; a chunk is dropped and the current line deleted, so Emacs's buffer
;; holds "world" and not "hello".
(in-repo %async
         (lambda ()
           (let ((status (wait-for-process
                          (magit-start-process
                           "/bin/sh" #f "-c"
                           "printf 'hello\\rworld\\n'"))))
             (test-equal "the carriage-return filter run finishes" 'exit status)
             (let ((proc (magit-process-buffer #t)))
               (test-assert "the text before the last ^M is gone"
                            (with-current-buffer proc
                              (let ((text (substring-no-properties
                                           (buffer-string))))
                                (string-contains text "\nworld\n"))))
               (with-current-buffer proc (set-buffer-modified-p #f))
               (kill-buffer proc)))))

;; `magit-parse-git-async' parses into its own stdout buffer.
(in-repo %async
         (lambda ()
           (let* ((proc (magit-parse-git-async "rev-parse" "HEAD"))
                  (status (wait-for-process proc)))
             (test-equal "parse-git-async finishes" 'exit status)
             (test-assert "its output buffer holds the parsed command's output"
                          (with-current-buffer (process-buffer proc)
                            (string-contains (substring-no-properties
                                              (buffer-string))
                                             (magit-rev-parse "HEAD"))))
             (test-assert "the command buffer and parsed mark are on the process"
                          (and (bufferp (process-get proc 'command-buf))
                               (integer? (process-get proc 'parsed))))
             (kill-buffer (process-buffer proc)))))

;; The credential helpers: the daemon is inert without a socket, and the
;; manager's prompt gate answers nil for anything but its question.
(test-assert "the credential daemon is on the hook"
             (memq magit-maybe-start-credential-cache-daemon
                   (*magit-credential-hook*)))
(test-equal "the credential daemon does nothing without a socket"
  #t
  (parameterize ((*magit-credential-cache-daemon-socket* #f))
    (not (magit-maybe-start-credential-cache-daemon))))
(test-equal "the credential manager ignores other prompts"
  #f (magit-process-git-credential-manager-core #f "Password: "))

;; with-editor is ported, and its runtime and filter setter are the
;; defaults of the seams this library declares (Emacs splices the
;; `with-editor*` macro into `magit-with-editor` and calls
;; `with-editor-set-process-filter` directly). Before this,
;; `magit-with-editor` signalled "magit-with-editor: with-editor is not
;; ported" - the error a commit hit - and the executable parameter was a
;; local #f, so no branch that needs an editor was ever taken.
(test-assert "the with-editor seams default to with-editor's"
  (and (procedure? (*with-editor*-function*))
       (procedure? (*with-editor-set-process-filter-function*))
       (eq? *with-editor-emacsclient-executable* with-editor-exe)))

;; `magit-with-editor` runs its body through with-editor's runtime; with
;; the client off, the sleeping editor is exported instead of starting a
;; server, which is what makes this safe in a batch test.
(test-equal "magit-with-editor exports an editor and runs the body"
  '(body-ran #t)
  (let ((buf (allocate-buffer)))
    (parameterize ((*current-buffer* buf)
                   (*with-editor-emacsclient-executable* #f))
      (with-current-buffer buf
        (set!buffer-default-directory (current-buffer) %async)
        (list (magit-with-editor 'body-ran)
              (let ((v (env-getenv "GIT_EDITOR")))
                (and (string? v)
                     (string-prefix? "sh -c" v))))))))

(test-assert "one binding for the popup option (re-exported from magit-git)"
  (eq? *magit-process-popup-time* %git-popup-time))
(test-assert "one binding for the error-message regexp hook"
  (eq? *magit-process-error-message-regexps* %git-error-regexps))
(parameterize ((*magit-process-popup-time* 2))
  (test-equal "and a change through one is seen through the other"
    2 (%git-popup-time)))

(test-end "schemacs_external_magit_process")
