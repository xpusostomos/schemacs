(define-library (schemacs userlock)
  ;; GNU Emacs's `lisp/userlock.el': handle file access contention
  ;; between multiple users.  The two entry points are
  ;; `ask-user-about-lock' and `ask-user-about-supersession-threat';
  ;; `filelock.scm' calls them through the parameters it declares.

  (import
    (except (scheme base) error)
    (scheme char)
    (only (schemacs filelock)
          *create-lockfiles* create-lockfiles
          *ask-user-about-lock-function*
          *ask-user-about-supersession-threat-function*
          *userlock--handle-unlock-error-function*
          buffer-file-truename)
    (only (schemacs files)
          expand-file-name get-file-buffer insert-file-contents
          revert-buffer buffer-file-coding-system file-truename)
    (only (schemacs fileio)
          file-name-nondirectory set-visited-file-modtime)
    (only (schemacs fns) concat)
    (only (schemacs buffer)
          current-buffer buffer-modified-p with-current-buffer
          buffer-local-value set-buffer-local-value! *case-fold-search*
          buffer-file-name)
    (only (schemacs coding) *coding-system-for-read*)
    (only (schemacs simple) *non-essential*)
    (only (schemacs subr) with-temp-buffer error-message-string signal error
          define-error)
    (only (schemacs editfns)
          compare-buffer-substrings buffer-size point-min point-max
          save-restriction widen with-demoted-errors format message insert)
    (only (schemacs search) string-match match-string save-match-data)
    (only (schemacs print) *standard-output*)
    (only (schemacs help) substitute-command-keys with-output-to-temp-buffer)
    (only (schemacs help-mode) help-mode)
    (only (schemacs minibuffer) read-char-choice)
    (only (schemacs keyboard) discard-input help-char *quit-flag* sit-for)
    (only (schemacs window) save-window-excursion)
    (only (schemacs dispnew) noninteractive ding)
    (only (schemacs core warnings) display-warning)
    (only (schemacs core cl-macs) cl-assert))

  (export ask-user-about-lock ask-user-about-lock-help
          ask-user-about-supersession-threat
          ask-user-about-supersession-help
          userlock--check-content-unchanged
          userlock--ask-user-about-supersession-threat
          userlock--handle-unlock-error)

  (begin

    (define-error 'file-locked "File is locked" 'file-error)
    (define-error 'file-supersession #f 'file-error)

    (define (ask-user-about-lock-help)
      (with-output-to-temp-buffer "*Help*"
        (with-current-buffer (*standard-output*)
          (insert
           (substitute-command-keys
            "It has been detected that you want to modify a file that someone else has
already started modifying in Emacs.

You can <\\`s'>teal the file; the other user becomes the
  intruder if (s)he ever unmodifies the file and then changes it again.
You can <\\`p'>roceed; you edit at your own (and the other user's) risk.
You can <\\`q'>uit; don't modify this file."))
          (help-mode))))

    (define (ask-user-about-lock file opponent)
      "Ask user what to do when he wants to edit FILE but it is locked by OPPONENT.
This function has a choice of three things to do:
  do (signal 'file-locked (list FILE OPPONENT))
    to refrain from editing the file
  return t (grab the lock on the file)
  return nil (edit the file even though it is locked).
You can redefine this function to choose among those three alternatives
in any way you like."
      (discard-input)
      (save-window-excursion
        (let* ((help-ch (integer->char help-char))
               (choices (list #\s #\q #\p #\S #\Q #\P (integer->char 7)
                             #\? help-ch))
              (prompt #f) (short-opponent #f) (short-file #f) (answer #f))
          (set! short-file
                (if (> (string-length file) 22)
                    (concat "..." (substring file (- (string-length file) 22)))
                    file))
          (set! short-opponent
                (if (> (string-length opponent) 25)
                    (save-match-data
                      (string-match " (pid [0-9]+)" opponent)
                      (concat (substring opponent 0 13) "..."
                              (match-string 0 opponent)))
                    opponent))
          (set! prompt
                (format
                 (substitute-command-keys
                  "%s locked by %s: (`s', `q', `p', `?')? ")
                 short-file short-opponent))
          (let loop ()
            (if answer
                #f
                (begin
                  (when noninteractive
                    (signal 'file-locked
                            (list file opponent
                                  "Cannot resolve lock conflict in batch mode")))
                  (let ((tem (char-downcase (read-char-choice prompt choices))))
                    (*quit-flag* #f)
                    (if (char=? tem help-ch)
                        (ask-user-about-lock-help)
                        (begin
                          (set! answer
                                (assoc tem
                                       (list (cons #\s #t)
                                             (cons #\q 'yield)
                                             (cons (integer->char 7) 'yield)
                                             (cons #\p #f)
                                             (cons #\? 'help))))
                          (cond
                           ((not answer)
                            (ding)
                            (message
                             (substitute-command-keys
                              "Please type `q', `s', or `p'; or `?' for help"))
                            (sit-for 3))
                           ((eq? (cdr answer) 'help)
                            (ask-user-about-lock-help)
                            (set! answer #f))
                           ((eq? (cdr answer) 'yield)
                            (signal 'file-locked (list file opponent)))))))
                  (loop))))
          (cdr answer))))

    (define (userlock--check-content-unchanged filename)
      (with-demoted-errors
          "Unchanged content check: %S"
        (cl-assert
         (or (not (buffer-file-truename))
             (string=? (expand-file-name filename)
                       (expand-file-name (buffer-file-truename)))))
        (save-restriction
          (widen)
          (let ((buf (current-buffer))
                (cs (buffer-file-coding-system (current-buffer)))
                (start (point-min))
                (end (point-max)))
            (if (with-temp-buffer
                  (parameterize ((*coding-system-for-read* cs)
                                 (*non-essential* #t))
                    (insert-file-contents filename))
                  (and (= (buffer-size) (- end start))
                       (= 0 (parameterize
                                ((*case-fold-search* #f))
                              (compare-buffer-substrings
                               buf start end
                               (current-buffer) (point-min) (point-max))))))
                (begin
                  (let ((buf (get-file-buffer (file-truename filename))))
                    (when buf
                      (with-current-buffer buf
                        (set-visited-file-modtime))))
                  'unchanged)
                #f)))))

    (define (userlock--ask-user-about-supersession-threat filename)
      "Called from filelock.c."
      (unless (userlock--check-content-unchanged filename)
        (ask-user-about-supersession-threat filename)))

    (define (ask-user-about-supersession-threat filename)
      "Ask a user who is about to modify an obsolete buffer what to do.
This function has two choices: it can return, in which case the modification
of the buffer will proceed, or it can (signal 'file-supersession (file)),
in which case the proposed buffer modification will not be made.

You can rewrite this to use any criterion you like to choose which one to do.
The buffer in question is current when this function is called."
      (discard-input)
      (save-window-excursion
        (let ((prompt
               (format
                (substitute-command-keys
                 "%s changed on disk; \
really edit the buffer? (`y', `n', `r' or `C-h') ")
                (file-name-nondirectory filename)))
              (choices (list #\y #\n #\r #\? (integer->char 8)))
              (answer #f))
          (when noninteractive
            (message "%s" prompt)
            (error "Cannot resolve conflict in batch mode"))
          (let loop ()
            (if answer
                #f
                (begin
                  (set! answer (read-char-choice prompt choices))
                  (cond ((memv answer (list #\? (integer->char 8)))
                         (ask-user-about-supersession-help)
                         (set! answer #f))
                        ((char=? answer #\r)
                         ;; Ask for confirmation if buffer modified
                         (revert-buffer #f (not (buffer-modified-p)))
                         (signal 'file-supersession
                                 (list "File reverted" filename)))
                        ((char=? answer #\n)
                         (signal 'file-supersession
                                 (list "File changed on disk" filename)))
                        ((char=? answer #\y))
                        (else (set! answer #f)))
                  (loop))))
          (message
           "File on disk now will become a backup file if you save these changes.")
          (set-buffer-local-value! (current-buffer) 'buffer-backed-up #f))))

    (define (ask-user-about-supersession-help)
      (with-output-to-temp-buffer "*Help*"
        (with-current-buffer (*standard-output*)
          (insert
           (substitute-command-keys
            "You want to modify a buffer whose disk file has changed
since you last read it in or saved it with this buffer.

If you say `y' to go ahead and modify this buffer,
you risk ruining the work of whoever rewrote the file.
If you say `r' to revert, the contents of the buffer are refreshed
from the file on disk.
If you say `n', the change you started to make will be aborted.

Usually, you should type `r' to get the latest version of the
file, then make the change again."))
          (help-mode))))

    (define (userlock--handle-unlock-error err)
      "Report an ERROR that occurred while unlocking a file."
      (when (create-lockfiles)
        (display-warning
         '(unlock-file)
         ;; There is no need to explain that this is an unlock error because
         ;; ERROR is a `file-error' condition, which explains this.
         (format "%s, ignored" (error-message-string err))
         ':warning)))

    ;; Install the callbacks `filelock.c' calls through its seams.
    (*ask-user-about-lock-function* ask-user-about-lock)
    (*ask-user-about-supersession-threat-function*
     ask-user-about-supersession-threat)
    (*userlock--handle-unlock-error-function* userlock--handle-unlock-error)
    ))

