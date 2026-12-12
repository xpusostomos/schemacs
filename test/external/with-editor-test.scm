;; Tests for `(schemacs external with-editor with-editor)': the
;; sleeping editor filter, the `with-editor' macros' environment, and
;; the shell-command wrappers, over this tree's server and process
;; layers.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) getpid random)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external with-editor with-editor)
       *with-editor-emacsclient-executable* *with-editor-sleeping-editor*
       with-editor with-editor* with-editor--setup
       with-editor-sleeping-editor-filter with-editor-process-filter
       with-editor-export-editor with-editor-export-git-editor
       with-editor--format-export with-editor-server-window
       with-editor-server-window-alist with-editor-mode
       with-editor-mode-variable with-editor-finish-query-functions
       with-editor-cancel-query-functions *with-editor-mode-lighter*
       with-editor-cancel shell-command-with-editor-mode)
 (only (schemacs process)
       start-process start-file-process process-live-p process-status
       accept-process-output delete-process process-filter get-buffer-process)
 (only (schemacs server)
       *server-name* *server-use-tcp* server-process server-stop
       server-socket-dir)
 (only (schemacs buffer)
       *current-buffer* allocate-buffer current-buffer get-buffer get-buffer-create
       buffer-name with-current-buffer
       with-current-buffer buffer-live-p erase-buffer
       set!buffer-default-directory buffer-local-value
       set-buffer-local-value! set!buffer-file-name buffer-modified-p)
 (only (schemacs editfns) message insert buffer-string current-message)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer*)
 (only (schemacs env) *process-environment* getenv setenv)
 (only (schemacs files) make-temp-file)
 (only (schemacs fileio) expand-file-name file-exists-p file-name-nondirectory)
 (only (schemacs search) string-match))

(define %ed (allocate-buffer))
(define %frame (new-frame %ed 24 80))
(*current-frame* %frame)
(*current-buffer* %ed)
(*frame-list* (list %frame))
(*echo-area-buffer* #f)

(define %name (string-append "we-test-" (number->string (getpid))))
(define %us (string (integer->char 31)))
(define %dir (make-temp-file "with-editor-test" #t))
(define %file (expand-file-name "note.txt" %dir))

(define (pump pred)
  (let loop ((n 0))
    (cond ((pred) #t)
          ((>= n 20000) #f)
          (else (accept-process-output #f 0) (loop (+ n 1))))))

(define (run-shell-and-wait command)
  ;; Start `sh -c COMMAND', collect its buffer text once it exits.
  (let ((buf (get-buffer-create (string-append "*we-out-"
                                               (number->string (random 100000))
                                               "*")))
        (proc #f))
    (set! proc (start-process "we-sh" (buffer-name buf) "sh" "-c" command))
    (pump (lambda () (not (process-live-p proc))))
    (accept-process-output proc 0.1)
    (with-current-buffer buf (buffer-string))))

(test-begin "schemacs_external_with_editor")

;;----------------------------------------------------------------------
;; The options and the sleeping editor value
;;----------------------------------------------------------------------
(test-assert "an emacsclient was located"
  (string? (*with-editor-emacsclient-executable*)))
(test-assert "the sleeping editor is the shell template"
  (string-match "WITH-EDITOR" *with-editor-sleeping-editor*))
(test-equal "the mode lighter is Emacs's"
  " WE" (*with-editor-mode-lighter*))
(test-equal "the export line is shell-quoted"
  " export E=a\\ b\n"
  (with-editor--format-export "E" "a b" #t))

;;----------------------------------------------------------------------
;; `with-editor' sets the child's $EDITOR
;;----------------------------------------------------------------------
(parameterize ((*server-name* %name))
  (with-editor
    (let ((out (run-shell-and-wait "printf %s \"$EDITOR\"")))
      (test-assert "EDITOR names the emacsclient"
        (string-match "emacsclient" out))
      (test-assert "and the socket"
        (string-match "--socket-name=" out)))))

;;----------------------------------------------------------------------
;; The sleeping editor is the fallback
;;----------------------------------------------------------------------
(parameterize ((*with-editor-emacsclient-executable* #f))
  (with-editor
    (test-equal "without an emacsclient EDITOR is the sleeping editor"
      *with-editor-sleeping-editor* (getenv "EDITOR"))))

(parameterize ((*with-editor-emacsclient-executable* #f))
  (with-editor "GIT_EDITOR"
    (test-equal "and a literal envvar names the variable"
      *with-editor-sleeping-editor* (getenv "GIT_EDITOR"))))

;;----------------------------------------------------------------------
;; The sleeping editor's edit request opens the file
;;----------------------------------------------------------------------
(test-assert "the edited file does not exist yet"
  (not (file-exists-p %file)))
(set! with-editor-server-window-alist
      (list (cons "note" (lambda (buffer) #f))))
(parameterize ((*server-name* %name))
  (with-editor-sleeping-editor-filter
   #f
   (string-append "WITH-EDITOR: 42 OPEN " %file %us %us " IN " %dir "\n")))
(test-equal "the filter visits the file"
  #t (and (get-buffer (file-name-nondirectory %file)) #t))
(test-equal "and puts it in with-editor-mode"
  #t (with-current-buffer (get-buffer "note.txt")
        (with-editor-mode-variable)))

;;----------------------------------------------------------------------
;; Advice on `start-file-process' gives the process our filter
;;----------------------------------------------------------------------
(parameterize ((*with-editor-emacsclient-executable* #f)
               (*server-name* %name))
  (with-editor
    (let* ((buf (get-buffer-create "*we-start*"))
           (proc (start-file-process "we-direct" buf "sh" "-c" "true")))
      (test-equal "the start-file-process advice attached the filter"
        with-editor-process-filter
        (process-filter proc))
      (delete-process proc))))

;;----------------------------------------------------------------------
;; server-stop cleans up
;;----------------------------------------------------------------------
(parameterize ((*server-name* %name))
  (server-stop))

;; `with-editor-cancel' (`with-editor.el:369') with no client: it saves
;; the buffer, deletes the file, kills the buffer, and says the message
;; the buffer-local `with-editor-cancel-message' procedure answers. A
;; regression test for two port slips: the post-cancel hook was *called*
;; as a function (it is a plain list here - "Wrong type to apply: ()"),
;; and the hooks now run through their merged values.
(test-equal '(#t #f "Bye now")
  (let* ((path (make-temp-file "with-editor-cancel-test"))
         (b (get-buffer-create "*with-editor-cancel-test*")))
    (with-current-buffer b
      (set!buffer-file-name b path)
      (insert "message text\n")
      (set-buffer-local-value! b 'with-editor-cancel-message
                               (lambda () "Bye now"))
      (with-editor-mode 1)
      (with-editor-cancel #f))
    (list (not (buffer-live-p b))
          (file-exists-p path)
          (current-message))))

(test-end "schemacs_external_with_editor")
