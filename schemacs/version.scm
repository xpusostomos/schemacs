(define-library (schemacs version)
  ;; GNU Emacs's `lisp/version.el', the part of it that is data. The
  ;; C half is `emacs.c' - `DEFVAR_LISP ("emacs-version", ...)',
  ;; `emacs.c:3594' - and the two numerals `version.el' derives from it.
  ;;
  ;; The value: this tree replicates GNU Emacs 31.1, and every
  ;; behavioural measurement in the tree is against 31.1, so the string
  ;; is that release's. Subprocesses are told `INSIDE_EMACS=<this>
  ;; ,comint' by `comint-exec-1', which is where Emacs puts the same
  ;; text.
  ;;
  ;; **Not carried, and why**: `version.el''s `emacs-version` *command*
  ;; (the one that prints the banner) and `emacs-build-time', `-number'
  ;; and `-system-configuration', which it prints. They are a display of
  ;; a build this tree does not have. The command also cannot share its
  ;; name with the variable in a Lisp-1, which is the name collision
  ;; `comment-add' and `tab-bar-separator' already carry.

  (import (scheme base)
          (only (guile) readlink string-rindex)
          (only (srfi srfi-13) string-contains)
          ;; The repository helpers of `version.el` (`:162'-`:248`) are
          ;; here beside the version data; they were not carried in the
          ;; first pass because nothing called them. TRAMP's `trampver`
          ;; calls them now.
          (only (schemacs lread) source-directory)
          (only (schemacs subr) with-temp-buffer)
          (only (schemacs callproc) call-process)
          (only (schemacs editfns)
                message goto-char point point-min line-end-position buffer-substring
                with-demoted-errors)
          (only (schemacs search) looking-at match-string)
          (only (schemacs fileio) file-name-as-directory)
          (only (schemacs buffer) call-with-buffer-local))

  (export emacs-version emacs-major-version emacs-minor-version
          invocation-name invocation-directory
          emacs-repository-version-git emacs-repository-branch-git
          emacs-repository-get-version emacs-repository-get-branch
          emacs-repository-version emacs-repository-branch
          source-directory)

  (begin

    (define invocation-name "se")
    ;; ^ `emacs.c''s `invocation-name': this tree's launcher.

    (define invocation-directory
      ;; `emacs.c''s `invocation-directory': the directory the program
      ;; was run from, resolved through `/proc/self/exe' where the
      ;; platform has it.
      (guard (e (else #f))
        (let* ((exe (readlink "/proc/self/exe"))
               (slash (string-rindex exe #\/)))
          (and slash (substring exe 0 (+ slash 1))))))

    (define emacs-version
      ;; GNU Emacs's `emacs-version` (`emacs.c:3594'): the release
      ;; string the build reports.
      ;;--------------------------------------------------------------
      "31.1")

    (define emacs-major-version
      ;; GNU Emacs's `emacs-major-version` (`version.el:57'): "Major
      ;; version number of Emacs, as an integer." The C is
      ;; `(string-to-number (match-string 0 (string-match "^[0-9]+"
      ;; emacs-version)))'.
      ;;--------------------------------------------------------------
      (let ((dot (string-contains emacs-version ".")))
        (string->number (substring emacs-version 0 dot))))

    (define emacs-minor-version
      ;; GNU Emacs's `emacs-minor-version` (`version.el:63'): "Minor
      ;; version number of Emacs, as an integer." The C's regexp is
      ;; "^[0-9]+\\.\\([0-9]+\\)".
      ;;--------------------------------------------------------------
      (let* ((dot (string-contains emacs-version "."))
             (rest (substring emacs-version (+ dot 1)))
             (dot2 (string-contains rest ".")))
        (string->number (if dot2 (substring rest 0 dot2) rest))))

    ;;----------------------------------------------------------------
    ;; Repository version - `version.el:162'-`:248'
    ;;----------------------------------------------------------------
    ;;
    ;; The Android arms (`emacs-repository-version-android',
    ;; `emacs-repository-branch-android') are not carried: this tree
    ;; runs on GNU/Linux and has no `(featurep 'android)`. The git
    ;; probes are `version.el`'s own.

    (define (emacs-repository-version-git dir)
      ;; GNU Emacs's `emacs-repository-version-git' (`version.el:162').
      ;;--------------------------------------------------------------
      (message "Waiting for git...")
      (with-temp-buffer
        (call-with-buffer-local
         'default-directory (file-name-as-directory dir)
         (lambda ()
           (and (eqv? 0
                      (with-demoted-errors "Error running git rev-parse: %S"
                        (call-process "git" #f (list #t #f) #f
                                      "rev-parse" "HEAD")))
                (begin (goto-char (point-min))
                       (looking-at "[[:xdigit:]]\\{40\\}"))
                (match-string 0))))))

    (define (emacs-repository-branch-git dir)
      ;; GNU Emacs's `emacs-repository-branch-git' (`version.el:219').
      ;;--------------------------------------------------------------
      (message "Waiting for git...")
      (with-temp-buffer
        (call-with-buffer-local
         'default-directory (file-name-as-directory dir)
         (lambda ()
           (and (eqv? 0
                      (with-demoted-errors
                          "Error running git rev-parse --abbrev-ref: %S"
                        (call-process "git" #f (list #t #f) #f
                                      "rev-parse" "--abbrev-ref" "HEAD")))
                (begin (goto-char (point-min))
                       (buffer-substring (point) (line-end-position))))))))

    (define emacs-repository-version #f)
    (set! emacs-repository-version emacs-repository-version)

    (define emacs-repository-branch #f)
    (set! emacs-repository-branch emacs-repository-branch)

    (define (emacs-repository-get-version . rest)
      ;; GNU Emacs's `emacs-repository-get-version' (`version.el:183'):
      ;; "Try to return as a string the repository revision of the Emacs
      ;; sources." The DIR optional is used instead of
      ;; `source-directory`; EXTERNAL is ignored, as there.
      ;;--------------------------------------------------------------
      (let ((dir (and (pair? rest) (car rest))))
        (emacs-repository-version-git (or dir source-directory))))

    (define (emacs-repository-get-branch . rest)
      ;; GNU Emacs's `emacs-repository-get-branch' (`version.el:231'):
      ;; "Try to return as a string the repository branch of the Emacs
      ;; sources."
      ;;--------------------------------------------------------------
      (let ((dir (and (pair? rest) (car rest))))
        (emacs-repository-branch-git (or dir source-directory))))

))
