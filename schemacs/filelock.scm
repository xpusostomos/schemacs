(define-library (schemacs filelock)
  ;; GNU Emacs's `src/filelock.c': lock files for editing.
  ;;
  ;; The representation is Emacs's: a symlink `.#FILE' holding
  ;; `USER@HOST.PID[:BOOT]', with a plain-file fallback on file systems
  ;; without links.  The low-level file primitives are Guile's; the
  ;; locking protocol is the C's.  Named departures (also in
  ;; DEPARTURES.md):
  ;;
  ;; * `create-lockfiles' is a parameter (`*create-lockfiles*') plus a
  ;;   buffer-local accessor pair, as for the tree's other C options.
  ;; * The Lisp callbacks the C calls (`make-lock-file-name',
  ;;   `get-truename-buffer', `ask-user-about-lock',
  ;;   `userlock--ask-user-about-supersession-threat' and
  ;;   `userlock--handle-unlock-error') arrive through parameters; the
  ;;   libraries that own them install the real functions.  The
  ;;   `make-lock-file-name' default is Emacs's no-transform rule.
  ;; * Boot time is `clock_gettime(CLOCK_BOOTTIME)' through a small FFI
  ;;   call (the C's `get_boot_time').
  ;; * `rename_lock_file' uses Guile's `link'/'rename-file' in place of
  ;;   `renameat2(RENAME_NOREPLACE)'; the race window is the same one
  ;;   the C's fallback accepts.

  (import
    (scheme base)
    (scheme char)
    (scheme file)
    (only (guile)
          logior getpid kill delete-file chmod readlink symlink link
          open-fdes fdopen close-port O_RDONLY O_NOFOLLOW O_WRONLY O_CREAT
          O_EXCL EEXIST ENOENT ENOTDIR EPERM ESRCH EINVAL ENOSYS ENAMETOOLONG
          system-error-errno catch dynamic-link dynamic-func rename-file)
    (only (system foreign)
          pointer->procedure int bytevector->pointer)
    (only (rnrs bytevectors)
          make-bytevector bytevector-s64-ref native-endianness)
    (only (schemacs custom) define-custom)
    (only (schemacs buffer)
          current-buffer buffer-list buffer-file-name bufferp
          buffer-modified-tick buffer-modified-p
          text-editor-save-modiff local-variable-p buffer-local-value
          set-buffer-local-value! *lock-file-function*
          *unlock-file-function*)
    (only (schemacs fileio)
          expand-file-name find-file-name-handler file-exists-p
          file-readable-p file-symlink-p verify-visited-file-modtime
          file-name-directory file-name-nondirectory
          make-temp-file-internal)
    (only (schemacs fns) concat)
    (only (schemacs subr)
          condition-case error-message-string)
    (only (schemacs editfns) user-login-name system-name)
    (only (schemacs errors) signal %condition-object? %condition-symbol))

  (export
   *create-lockfiles* create-lockfiles set!create-lockfiles
   lock-file unlock-file lock-buffer unlock-buffer file-locked-p
   buffer-file-truename
   *make-lock-file-name-function*
   *get-truename-buffer-function*
   *buffer-file-truename-function*
   *ask-user-about-lock-function*
   *ask-user-about-supersession-threat-function*
   *userlock--handle-unlock-error-function*)

  (begin

    ;;------------------------------------------------------------------
    ;; Options
    ;;------------------------------------------------------------------

    (define-custom *create-lockfiles* #t
      "Non-nil means use lockfiles to avoid editing collisions.
The name of the (per-buffer) lockfile is constructed by prepending
\".#\" to the name of the file being locked.  See also `lock-buffer' and
Info node `(Emacs)Interlocking'."
      :type 'boolean
      :group 'files
      :version "24.3")
    ;; ^ GNU Emacs's `create-lockfiles' (`filelock.c:817').

    (define (create-lockfiles)
      "The buffer-local value of `create-lockfiles'."
      (let ((buf (current-buffer)))
        (if (and buf
                 (local-variable-p 'create-lockfiles buf))
            (buffer-local-value buf 'create-lockfiles)
            (*create-lockfiles*))))

    (define (set!create-lockfiles value)
      (set-buffer-local-value! (current-buffer) 'create-lockfiles value))

    ;;------------------------------------------------------------------
    ;; Seams to the Lisp libraries above this one
    ;;------------------------------------------------------------------

    (define *make-lock-file-name-function*
      (make-parameter
       (lambda (filename)
         ;; Emacs's default with `lock-file-name-transforms' nil.
         (let ((dir (file-name-directory filename))
               (base (file-name-nondirectory filename)))
           (expand-file-name (concat dir ".#" base))))))
    ;; ^ `files.el''s `make-lock-file-name'.

    (define *get-truename-buffer-function*
      (make-parameter (lambda (filename) #f)))
    ;; ^ `files.el''s `get-truename-buffer'.

    (define *buffer-file-truename-function*
      (make-parameter (lambda (buffer) (buffer-file-name buffer))))
    ;; ^ `buffer-file-truename', a buffer field in Emacs; the files
    ;;   library installs the truename-aware reader.

    (define *ask-user-about-lock-function*
      (make-parameter
       (lambda (file opponent)
         (error "ask-user-about-lock is not defined"))))
    ;; ^ `userlock.el''s `ask-user-about-lock'.

    (define *ask-user-about-supersession-threat-function*
      (make-parameter
       (lambda (filename)
         (error "ask-user-about-supersession-threat is not defined"))))
    ;; ^ `userlock.el''s `ask-user-about-supersession-threat'.

    (define *userlock--handle-unlock-error-function*
      (make-parameter
       (lambda (err)
         (error "userlock--handle-unlock-error is not defined"))))
    ;; ^ `userlock.el''s `userlock--handle-unlock-error'.

    (define (buffer-file-truename . args)
      "Return the truename of the file BUFFER visits."
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        ((*buffer-file-truename-function*) buffer)))

    ;;------------------------------------------------------------------
    ;; Small OS helpers
    ;;------------------------------------------------------------------

    (define (%errno-of thunk)
      "Call THUNK, answering #f on success or the system errno."
      (catch 'system-error
        (lambda () (thunk) #f)
        (lambda args (system-error-errno args))))

    (define (%call-with-errno thunk)
      "Call THUNK, answering (ok . value) or (errno . #f)."
      (catch 'system-error
        (lambda () (cons #t (thunk)))
        (lambda args (cons #f (system-error-errno args)))))

    (define %clock-gettime
      (let* ((lib (dynamic-link))
             (fn (pointer->procedure
                  int (dynamic-func "clock_gettime" lib) (list int '*))))
        fn))

    (define %eloop 40)
    ;; ^ Linux's `ELOOP' (`asm-generic/errno.h'): Guile does not export it.
    (define %clock-boottime 7)
    ;; ^ Linux's `CLOCK_BOOTTIME' (`bits/time.h').

    (define (%get-boot-sec)
      "Return the time of the last system boot, or 0 if unavailable."
      ;; `filelock.c''s `get_boot_sec', over the C library's
      ;; `clock_gettime'; the time_t is a signed 64-bit word here.
      (let ((ts (make-bytevector 16 0)))
        (if (= 0 (%clock-gettime %clock-boottime (bytevector->pointer ts)))
            (bytevector-s64-ref ts 0 (native-endianness))
            0)))

    (define (%get-boot-sec-cached)
      ;; `get_boot_time' caches its answer; one boot time per process.
      (let ((cached %boot-sec))
        (if cached
            cached
            (let ((now (%get-boot-sec)))
              (set! %boot-sec now)
              now))))

    (define %boot-sec #f)

    ;;------------------------------------------------------------------
    ;; Lock file format
    ;;------------------------------------------------------------------

    (define-record-type <lock-info>
      (make-lock-info content at dot colon)
      lock-info?
      (content lock-info-content)
      ;; Indexes into CONTENT: the last '@', the last '.' after it, and
      ;; the start of the boot-time suffix ('\0' equivalent is LENGTH).
      (at lock-info-at)
      (dot lock-info-dot)
      (colon lock-info-colon))

    (define (%last-index string char end)
      "Index of the last CHAR before END, or #f."
      (let loop ((i (- end 1)))
        (cond ((< i 0) #f)
              ((char=? (string-ref string i) char) i)
              (else (loop (- i 1))))))

    (define (%integer-prefixed? string index)
      "Whether STRING at INDEX starts a decimal integer."
      (let ((len (string-length string)))
        (and (< index len)
             (let ((j (if (char=? (string-ref string index) #\-)
                          (+ index 1)
                          index)))
               (and (< j len)
                    (char-numeric? (string-ref string j)))))))

    (define (%scan-integer string index)
      "Return the index just past the integer starting at INDEX."
      (let* ((j (if (char=? (string-ref string index) #\-)
                    (+ index 1)
                    index))
             (len (string-length string)))
        (let loop ((j j))
          (if (and (< j len) (char-numeric? (string-ref string j)))
              (loop (+ j 1))
              j))))

    (define (%within-one-second a b)
      (let ((diff (- a b)))
        (and (<= -1 diff) (<= diff 1))))

    (define (%valid-process-id? pid)
      (and (integer? pid) (> pid 0) (<= pid 2147483647)))

    (define (%process-alive? pid)
      ;; kill (pid, 0): success or EPERM means it exists; ESRCH (or any
      ;; other error) means it does not.
      (let ((errno (%errno-of (lambda () (kill pid 0)))))
        (or (not errno) (= errno EPERM))))

    (define (%read-lock-data lfname)
      "Read LFNAME into #(OK . STRING) or #(ERRNO . #f)."
      (let loop ()
        (let ((res (%call-with-errno (lambda () (readlink lfname)))))
          (if (car res)
              res
              (let ((errno (cdr res)))
                (if (= errno EINVAL)
                    ;; Not a symlink: read it as a plain file, without
                    ;; following a link that replaced it meanwhile.
                    (let ((res2
                           (%call-with-errno
                            (lambda ()
                              (let* ((fd (open-fdes
                                          lfname
                                          (logior O_RDONLY O_NOFOLLOW)))
                                     (port (fdopen fd "r")))
                                (dynamic-wind
                                  (lambda () #f)
                                  (lambda ()
                                    (let loop ((count 0) (out '()))
                                      (if (>= count 8193)
                                          (list->string (reverse out))
                                          (let ((c (read-char port)))
                                            (if (eof-object? c)
                                                (list->string (reverse out))
                                                (loop (+ count 1)
                                                      (cons c out)))))))
                                  (lambda () (close-port port))))))))
                      (if (car res2)
                          res2
                          (let ((errno2 (cdr res2)))
                            (if (= errno2 %eloop)
                                (loop)
                                (cons #f errno2)))))
                    (cons #f errno)))))))

    (define (%owner-other? content at dot pid boot)
      "Compare the host and pid of a parsed lock against this process."
      (let* ((linkhost (substring content (+ at 1) dot))
             (sysname (system-name))
             (on-current-host
              (if (not sysname)
                  (= (string-length linkhost) 0)
                  (and (= (string-length linkhost) (string-length sysname))
                       (let loop ((i 0))
                         (if (>= i (string-length linkhost))
                             #t
                             (let* ((ch (string-ref sysname i))
                                    (expected (if (char=? ch #\@) #\- ch)))
                               (and (char=? (string-ref linkhost i) expected)
                                    (loop (+ i 1))))))))))
        (if (not on-current-host)
            'other
            (if (= pid (getpid))
                'own
                (if (and (%valid-process-id? pid)
                         (%process-alive? pid)
                         (or (= boot 0)
                             (%within-one-second boot (%get-boot-sec-cached))))
                    'other
                    #f)))))

    (define (%current-lock-owner lfname)
      "Answer (OWNER . INFO), OWNER being free, own, other, or an errno.
INFO is a `<lock-info>' when OWNER is other."
      (let ((res (%read-lock-data lfname)))
        (if (not (car res))
            (let ((errno (cdr res)))
              (if (or (= errno ENOENT) (= errno ENOTDIR))
                  (cons 'free #f)
                  (cons errno #f)))
            (let* ((content (cdr res))
                   (len (string-length content)))
              (cond
               ((> len 8192)
                (cons ENAMETOOLONG #f))
               ((= len 0)
                ;; Empty lock file: treat as stale below.
                (let ((errno (%errno-of (lambda () (delete-file lfname)))))
                  (cons (if (and errno (not (= errno ENOENT))) errno 'free)
                        #f)))
               (else
                (let ((at (%last-index content #\@ len)))
                  (if (not at)
                      (cons EINVAL #f)
                      (let ((dot (%last-index content #\. len)))
                        (if (or (not dot)
                                (<= dot at)
                                (not (%integer-prefixed? content (+ dot 1))))
                            (cons EINVAL #f)
                            (let* ((pid-start (+ dot 1))
                                   (pid-end (%scan-integer content pid-start))
                                   (raw-pid (string->number
                                             (substring content pid-start pid-end)))
                                   (pid (if (and (integer? raw-pid)
                                                 (>= raw-pid 0))
                                            raw-pid
                                            -1)))
                              (if (not (or (= pid-end len)
                                           (char=? (string-ref content pid-end)
                                                   #\:)))
                                  (cons EINVAL #f)
                                  (let ((ok #t)
                                        (boot 0))
                                    (if (< pid-end len)
                                        (let ((bstart (+ pid-end 1)))
                                          (if (not (%integer-prefixed?
                                                    content bstart))
                                              (set! ok #f)
                                              (let* ((bend (%scan-integer
                                                            content bstart))
                                                     (raw-boot
                                                      (string->number
                                                       (substring content
                                                                  bstart bend))))
                                                (if (or (not (= bend len))
                                                        (not (integer? raw-boot)))
                                                    (set! ok #f)
                                                    (set! boot raw-boot))))))
                                    (if (not ok)
                                        (cons EINVAL #f)
                                        (let* ((info (make-lock-info
                                                      content at dot pid-end))
                                               (owner (%owner-other?
                                                       content at dot pid boot)))
                                          (if owner
                                              (cons owner info)
                                              ;; Owner dead or bogus:
                                              ;; zap the lock file.
                                              (let ((errno
                                                     (%errno-of
                                                      (lambda ()
                                                        (delete-file lfname)))))
                                                (cons (if (and errno
                                                               (not (= errno
                                                                       ENOENT)))
                                                          errno
                                                          'free)
                                                      #f))))))))))))))))))

    ;;------------------------------------------------------------------
    ;; Creating and testing locks
    ;;------------------------------------------------------------------

    (define (%rename-lock-file old new force)
      "Rename OLD to NEW; without FORCE, do not replace an existing NEW.
Answer #f on success or the errno."
      (if force
          (or (%errno-of (lambda () (rename-file old new))) #f)
          (let ((err (%errno-of (lambda () (link old new)))))
            (if (not err)
                (let ((uerr (%errno-of (lambda () (delete-file old)))))
                  (if (or (not uerr) (= uerr ENOENT)) #f uerr))
                (if (and (not (= err ENOSYS)) (not (= err EPERM)))
                    err
                    (if (file-exists-p new)
                        EEXIST
                        (or (%errno-of (lambda () (rename-file old new)))
                            #f)))))))

    (define (%create-lock-file lfname info force)
      "Create lock LFNAME with contents INFO; answer 0 or an errno."
      (let* ((err1 (%errno-of (lambda () (symlink info lfname)))))
        (let* ((err (if (and err1 (= err1 EEXIST) force)
                        (begin
                          (%errno-of (lambda () (delete-file lfname)))
                          (%errno-of (lambda () (symlink info lfname))))
                        err1)))
          (if (or (not err) (= err 0))
              0
              (if (memv err (list ENOSYS EPERM ENAMETOOLONG))
                  ;; Fall back to a nonce regular file renamed into place.
                  (let* ((lfdir (file-name-directory lfname))
                         (prefix (concat lfdir ".#-emacs")))
                    (let ((nonce
                           (condition-case e
                               (make-temp-file-internal prefix #t "" #f)
                             (error #f))))
                      (if (not nonce)
                          err
                          (let* ((write-err
                                  (%errno-of
                                   (lambda ()
                                     (call-with-output-file nonce
                                       (lambda (port)
                                         (write-string info port))))))
                                 (err (or write-err
                                          (%errno-of
                                           (lambda () (chmod nonce #o644))))))
                            (if err
                                (begin
                                  (%errno-of
                                   (lambda () (delete-file nonce)))
                                  err)
                                (let ((rerr
                                       (%rename-lock-file nonce lfname force)))
                                  (when rerr
                                    (%errno-of
                                     (lambda () (delete-file nonce))))
                                  rerr))))))
                  err)))))

    (define (%lock-file-1 lfname force)
      "Try to create lock LFNAME; answer 0 or an errno."
      (let* ((boot (%get-boot-sec-cached))
             (user (or (user-login-name) ""))
             (host (or (system-name) ""))
             (host (let loop ((i 0) (out '()))
                     (if (>= i (string-length host))
                         (list->string (reverse out))
                         (let ((c (string-ref host i)))
                           (loop (+ i 1)
                                 (cons (if (char=? c #\@) #\- c) out))))))
             (info (concat user "@" host "."
                           (number->string (getpid))
                           (if (> boot 0)
                               (concat ":" (number->string boot))
                               ""))))
        (%create-lock-file lfname info force)))

    (define (%lock-if-free lfname)
      "Try LFNAME; answer (owner . info), owner free or other or errno."
      (let loop ()
        (let ((err (%lock-file-1 lfname #f)))
          (if (not (= err 0))
              (if (= err EEXIST)
                  (let ((owner (%current-lock-owner lfname)))
                    (if (eq? (car owner) 'free)
                        (loop)
                        (if (eq? (car owner) 'own)
                            (cons 'free #f)
                            owner)))
                  (cons err #f))
              (cons 'free #f)))))

    ;;------------------------------------------------------------------
    ;; Lisp entry points
    ;;------------------------------------------------------------------

    (define (%lock-file-internal fn)
      "Lock FN; answer #f."
      (let ((lfname #f))
        (when (create-lockfiles)
          (set! lfname ((*make-lock-file-name-function*) fn))
          (if (not lfname)
              (set! lfname #f)))
        ;; See if this file is visited and has changed on disk since it
        ;; was visited.
        (let ((subject-buf ((*get-truename-buffer-function*) fn)))
          (when (and subject-buf
                     (not (verify-visited-file-modtime subject-buf))
                     (file-exists-p fn)
                     (not (and lfname
                               (eq? (car (%current-lock-owner lfname)) 'own))))
            ((*ask-user-about-supersession-threat-function*) fn)))
        ;; Don't do locking if the user has opted out (lfname nil).
        (when lfname
          (let ((owner (%lock-if-free lfname)))
            (when (eq? (car owner) 'other)
              (let* ((info (cdr owner))
                     (content (lock-info-content info))
                     (dot (lock-info-dot info))
                     (colon (lock-info-colon info))
                     (attack-info
                      (concat (substring content 0 dot)
                              " (pid "
                              (substring content (+ dot 1) colon)
                              ")")))
                (let ((attack ((*ask-user-about-lock-function*)
                               fn attack-info)))
                  (when attack
                    (%lock-file-1 lfname #t))))))))
      #f)

    (define (lock-file file)
      "Check whether FILE was modified since it was visited, and lock it.
If user option `create-lockfiles' is nil, this does not create
a lock file for FILE, but it still checks whether FILE was modified
outside of the current Emacs session, and if so, asks the user
whether to modify FILE."
      (unless (string? file)
        (error "Wrong type argument: stringp, ~s" file))
      (let ((handler (find-file-name-handler file 'lock-file)))
        (if handler
            (handler 'lock-file file)
            (begin
              (%lock-file-internal file)
              #f))))

    (define (%unlock-file-internal fn)
      "Unlock FN; return #f or signal a file error."
      (let ((lfname ((*make-lock-file-name-function*) fn)))
        (if (not lfname)
            #f
            (let ((owner (%current-lock-owner lfname)))
              (cond
               ((or (eq? (car owner) 'free)
                    (eq? (car owner) 'other))
                #f)
               ((eq? (car owner) 'own)
                (let ((errno (%errno-of (lambda () (delete-file lfname)))))
                  (if (and errno (not (= errno ENOENT)))
                      (signal 'file-error
                              (list "Unlocking file" fn)))) )
               (else
                (signal 'file-error (list "Unlocking file" fn))))))))

    (define (unlock-file file)
      "Unlock FILE."
      (unless (string? file)
        (error "Wrong type argument: stringp, ~s" file))
      (let ((handler (find-file-name-handler file 'unlock-file)))
        (if handler
            (begin
              (handler 'unlock-file file)
              #f)
            (condition-case err
                (begin
                  (%unlock-file-internal file)
                  #f)
              (file-error
               ((*userlock--handle-unlock-error-function*) err)
               #f)))))

    (define (lock-buffer . rest)
      "Lock FILE, if current buffer is modified.
FILE defaults to current buffer's visited file,
or else nothing is done if current buffer isn't visiting a file.

If the option `create-lockfiles' is nil, this does nothing."
      (let ((file (if (pair? rest) (car rest) (buffer-file-truename))))
        (when (and file (not (string? file)))
          (error "Wrong type argument: stringp, ~s" file))
        (when (and (< (text-editor-save-modiff (current-buffer))
                      (buffer-modified-tick (current-buffer)))
                   file)
          (lock-file file)))
      #f)

    (define (unlock-buffer)
      "Unlock the file visited in the current buffer.
If the buffer is not modified, this does nothing because the file
should not be locked in that case.  It also does nothing if the
current buffer is not visiting a file, or is not locked.  Handles file
system errors by calling `display-warning' and continuing as if the
error did not occur."
      (let ((file (buffer-file-truename)))
        (when (and (< (text-editor-save-modiff (current-buffer))
                      (buffer-modified-tick (current-buffer)))
                   (string? file))
          (unlock-file file)))
      #f)

    (define (file-locked-p filename)
      "Return a value indicating whether FILENAME is locked.
The value is nil if the FILENAME is not locked,
t if it is locked by you, else a string saying which user has locked it."
      (let ((handler (find-file-name-handler filename 'file-locked-p)))
        (if handler
            (handler 'file-locked-p filename)
            (let ((lfname ((*make-lock-file-name-function*) filename)))
              (if (not lfname)
                  #f
                  (let ((owner (%current-lock-owner lfname)))
                    (cond
                     ((eq? (car owner) 'own) #t)
                     ((eq? (car owner) 'other)
                      (let* ((info (cdr owner))
                             (content (lock-info-content info)))
                        (substring content 0 (lock-info-at info))))
                     ((eq? (car owner) 'free) #f)
                     (else
                      (signal 'file-error
                              (list "Testing file lock" filename))))))))))

    ;; Install the `buffer.c' and `insdel.c' seams (the C reads global
    ;; variables from filelock.c; here the callers are below this library).
    (*lock-file-function* lock-file)
    (*unlock-file-function* unlock-file)
)
)
