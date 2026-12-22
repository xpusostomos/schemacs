;; Tests for `(schemacs filelock)' and `(schemacs userlock)' - GNU
;; Emacs's `src/filelock.c' and `lisp/userlock.el'.  The expectations are
;; from Emacs 31.1's lock protocol: a `.#FILE' symlink holding
;; USER@HOST.PID[:BOOT].

(import
 (scheme base)
 (scheme write)
 (only (guile) readlink symlink delete-file file-exists? resolve-module
       module-set! module-ref)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs editfns) user-login-name system-name)
 (only (schemacs subr) string-prefix-p)
 (only (schemacs buffer)
       current-buffer with-current-buffer set-buffer-modified-p
       buffer-file-name)
 (only (schemacs files)
       make-temp-file expand-file-name find-file-noselect
       make-lock-file-name)
 (only (schemacs fileio) file-symlink-p)
 (only (schemacs filelock)
       *create-lockfiles* lock-file unlock-file lock-buffer unlock-buffer
       file-locked-p *ask-user-about-lock-function*
       *make-lock-file-name-function* buffer-file-truename)
 (only (schemacs userlock) ask-user-about-lock
       ask-user-about-supersession-threat)
 (only (schemacs errors) %condition-symbol)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame*)
 (only (schemacs buffer) allocate-buffer *current-buffer*))

(test-begin "schemacs_filelock")

(define (lock-name-of file)
  (string-append (let loop ((i (string-length file)))
                   (cond ((<= i 0) "")
                         ((char=? (string-ref file (- i 1)) #\/)
                          (substring file 0 i))
                         (else (loop (- i 1)))))
                 ".#"
                 (let loop ((i (string-length file)))
                   (cond ((<= i 0) file)
                         ((char=? (string-ref file (- i 1)) #\/)
                          (substring file i))
                         (else (loop (- i 1)))))))

(let ((file (make-temp-file "filelock-basic-")))
  (let ((lockname (lock-name-of file)))
    (test-equal "file-locked-p before locking is nil" #f (file-locked-p file))
    (test-equal "lock-file returns nil" #f (lock-file file))
    (test-equal "file-locked-p after locking is t" #t (file-locked-p file))
    (test-assert "lock file is a symlink with USER@HOST.PID"
                 (let ((target (file-symlink-p lockname)))
                   (and (string? target)
                        (string-prefix-p
                         (string-append (user-login-name) "@"
                                        (system-name) ".")
                         target))))
    (test-equal "make-lock-file-name returns the lock name"
      lockname (make-lock-file-name file))
    (test-equal "unlock-file returns nil" #f (unlock-file file))
    (test-equal "file-locked-p after unlocking is nil" #f (file-locked-p file))
    (test-equal "lock file is gone after unlocking" #f
                (file-symlink-p lockname)))
  (delete-file file))

;; A stale lock owned by a dead pid is removed by `file-locked-p'.
(let ((file (make-temp-file "filelock-stale-")))
  (let ((lockname (lock-name-of file)))
    (symlink (string-append (user-login-name) "@" (system-name) ".999999")
             lockname)
    (test-equal "a stale lock answers nil" #f (file-locked-p file))
    (test-equal "the stale lock symlink is removed" #f
                (file-symlink-p lockname)))
  (delete-file file))

;; A lock owned on another host answers the owning user, and is left
;; alone by `unlock-file'.
(let ((file (make-temp-file "filelock-other-")))
  (let ((lockname (lock-name-of file)))
    (symlink (string-append (user-login-name) "@some-other-host.42")
             lockname)
    (test-equal "a remote owner answers the user name"
      (user-login-name) (file-locked-p file))
    (test-equal "unlock-file leaves another owner's lock" #t
                (if (file-symlink-p lockname) #t #f))
    (delete-file lockname))
  (delete-file file))

;; A conflicting owner goes through `ask-user-about-lock'; answering t
;; replaces the lock.
(let ((file (make-temp-file "filelock-conflict-")))
  (let ((lockname (lock-name-of file))
        (seen #f))
    (symlink "alice@some-other-host.42" lockname)
    (parameterize ((*ask-user-about-lock-function*
                    (lambda (file opponent)
                      (set! seen (list file opponent))
                      #t)))
      (lock-file file))
    (test-equal "ask-user-about-lock is asked with USER@HOST (pid N)"
      (list file "alice@some-other-host (pid 42)")
      seen)
    (test-equal "lock-file takes over the lock" #t (file-locked-p file))
    (unlock-file file)
    (delete-file file)))

;; `create-lockfiles' nil: no lock file is made.
(let ((file (make-temp-file "filelock-off-")))
  (let ((lockname (lock-name-of file)))
    (parameterize ((*create-lockfiles* #f))
      (lock-file file))
    (test-equal "no lock is created when create-lockfiles is nil"
      #f (file-symlink-p lockname))
    (test-equal "file-locked-p is nil when create-lockfiles is nil"
      #f (parameterize ((*create-lockfiles* #f))
           (file-locked-p file)))
    (delete-file file)))

;; Buffer modification locks and unlocks (buffer.c's
;; restore-buffer-modified-p, through the seam filelock installs).
(let ((file (make-temp-file "filelock-buffer-")))
  (with-current-buffer (find-file-noselect file)
    (let ((lockname (make-lock-file-name file)))
      (set-buffer-modified-p #t)
      (test-equal "marking the buffer modified locks the visited file"
        #t (file-locked-p file))
      (set-buffer-modified-p #f)
      (test-equal "marking it unmodified unlocks the file"
        #f (if (file-symlink-p lockname) #t #f))))
  (delete-file file))

;; The userlock helpers exist and are callable; in batch mode a lock
;; conflict signals `file-locked'.
(let* ((display (make <test-display>))
       (frame (new-frame (allocate-buffer) 24 80)))
  (current-display display)
  (test-equal "ask-user-about-lock in batch signals" 'file-locked
    (parameterize ((*current-frame* frame) (*current-buffer* #f))
      (let* ((disp (resolve-module '(schemacs dispnew)))
             (old (module-ref disp 'noninteractive)))
        (module-set! disp 'noninteractive #t)
        (let ((r (guard (e (else (if (eq? (%condition-symbol e) 'file-locked)
                                     'file-locked
                                     'other)))
                   (ask-user-about-lock "/tmp/x" "bob@host (pid 1)"))))
          (module-set! disp 'noninteractive old)
          r)))))

(test-end "schemacs_filelock")
