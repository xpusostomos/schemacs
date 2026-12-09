(define-library (schemacs vc ediff-util)
  ;; GNU Emacs's `lisp/vc/ediff-util.el' (Emacs 31.1) - **the first
  ;; tranche**: the functions the libraries below this one call through
  ;; seam parameters, plus the ones they stand on
  ;; (`ediff-util.el:3039'-`:3132' `ediff-make-temp-file',
  ;; `:3554'-`:3614' the diff-region readers, `:3652'-`:3668'
  ;; `ediff-make-bullet-proof-overlay', `:3804' the buffer-name
  ;; generator).
  ;;
  ;; **What installing these does.** ediff-diff, ediff-merg and
  ;; ediff-mult declare their calls into ediff-util as `*ediff-...-
  ;; function*' seam parameters whose defaults signal. This library
  ;; installs the six that this tranche provides as it loads, so the
  ;; machinery those libraries built can now run end to end without a
  ;; stub.
  ;;
  ;; **What is left of the file**, in Emacs's order, with what each
  ;; waits on - this is the resume list:
  ;;
  ;;   * `ediff-mode' (`:51') and the keymap cluster (`:102'-`:225'):
  ;;     `ediff-setup-keymap' binds `ctl-x-5-map' and the menu; the
  ;;     tree has `define-key' and the menu machinery.
  ;;   * `ediff-setup' (`:244') - the job starter: it builds the
  ;;     control buffer, calls ediff-wind's window setup and
  ;;     ediff-diff's `ediff-setup-diff-regions-function'.
  ;;   * `ediff-setup-control-buffer' (`:519') - installs this
  ;;     library's seams into the control buffer and runs
  ;;     `ediff-save-variables' (the `defsubst' at `:3933').
  ;;   * `ediff-arrange-autosave-in-merge-jobs' (`:571'),
  ;;     `ediff-update-diffs' (`:594'), `ediff-revert-buffers-then-
  ;;     recompute-diffs' (`:687').
  ;;   * `ediff-recenter' (`:721') and its two helpers (`:817',
  ;;     `:841') - the caller ediff-merg's seam waits on.
  ;;   * the toggles (`:861'-`:1414'), the scrolling (`:1452'-
  ;;     `:1567'), `ediff-position-region' and the region-size
  ;;     arithmetic (`:1568'-`:1670'), navigation (`:1671'-`:1790'),
  ;;     `ediff-diff-at-point' (`:1840'), `ediff-copy-diff' (`:1954',
  ;;     ediff-merg's seam) and the save/pop restore family
  ;;     (`:2032'-`:2146').
  ;;   * the regexp toggles and matchers (`:2147'-`:2341'), quit
  ;;     (`:2342'-`:2600'), `ediff-maybe-save-and-delete-merge'
  ;;     (`:2627' - the standard `ediff-quit-merge-hook' waits on),
  ;;     suspend (`:2699'-`:2747'), `ediff-status-info' (`:2748'),
  ;;     select/unselect and highlighting (`:2862'-`:3037').
  ;;   * `ediff-read-file-name' (`:3039'), the file-verify pair
  ;;     (`:3132'-`:3190'), `ediff-save-buffer' (`:3191'), the region
  ;;     and window comparison cluster (`:3222'-`:3502'), the diff
  ;;     flagging and `ediff-compute-custom-diffs-maybe' (`:3307',
  ;;     ediff-mult's seam), `ediff-show-diff-output' (`:3339').
  ;;   * `ediff-restore-highlighting' (`:3616'), the diff-vector
  ;;     clearer (`:3629'), `ediff-make-current-diff-overlay'
  ;;     (`:3669' - needs the buffer-local overlay alist read without
  ;;     `symbol-value': see ediff-init's header), `ediff-other-buffer'
  ;;     (`:3688'), `ediff-submit-report' (`:3814'), the rest.
  ;;
  ;; **Departures in this tranche.**
  ;;
  ;;   * `ediff-make-temp-file' binds `coding-system-for-write' to
  ;;     `ediff-coding-system-for-write', whose Emacs default is
  ;;     `emacs-internal' - a coding system iconv has no counterpart
  ;;     for. `no-conversion' (the bytes exactly as they are) is the
  ;;     stand-in, named here; any other value of the option is used as
  ;;     it stands.
  ;;   * The C's `find-file-name-handler' and `msdos-long-file-names'
  ;;     arms of `ediff-make-temp-file' have no counterpart (no
  ;;     file-name handlers, no MS-DOS) and are named at the code.
  ;;   * `ediff-make-bullet-proof-overlay' `eval's BEG and END when
  ;;     they are not numbers; a Scheme library has no `eval' for
  ;;     Elisp forms, so numbers and markers are taken as they stand
  ;;     and anything else signals - `ediff-diff' passes positions.
  ;;   * `(error ediff-BAD-DIFF-NUMBER THIS-COMMAND ...)' formats with
  ;;     Emacs's `format' here (the tree's `error' takes Guile's `~a'),
  ;;     and `this-command', a procedure, is shown by its name.
  (import
    (scheme base)
    (only (guile) parameterize procedure-name)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs buffer) get-buffer get-buffer-create current-buffer
          *current-buffer* with-current-buffer buffer-local-value
          make-overlay overlay-get overlay-put overlay-buffer buffer-live-p
          buffer-file-name default-directory)
    (only (schemacs editfns) point point-min point-max goto-char message
          format buffer-substring char-after save-excursion)
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs fns) concat %length)
    (only (schemacs fileio) set-file-modes file-name-as-directory
          expand-file-name file-directory-p file-name-nondirectory
          file-name-directory)
    (only (schemacs files) make-temp-file write-region
          convert-standard-filename temporary-file-directory
          delete-file read-file-name)
    (only (schemacs minibuffer) format-prompt)
    (only (schemacs buffer) default-directory overlay-buffer)
    (only (schemacs coding) *coding-system-for-write*)
    (only (schemacs subr) user-error)
    (only (schemacs vc ediff-init)
          ediff-buffer-A ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer
          ediff-control-buffer ediff-get-buffer ediff-buffer-live-p
          ediff-with-current-buffer ediff-get-diff-overlay
          ediff-overlay-start ediff-overlay-end ediff-overlay-put
          ediff-current-difference ediff-number-of-differences
          ediff-abbreviate-file-name
          ediff-3way-comparison-job-value ediff-3way-job-value
          ediff-word-mode ediff-narrow-bounds
          ediff-KILLED-VITAL-BUFFER ediff-NO-DIFFERENCES
          ediff-BAD-DIFF-NUMBER
          ediff-coding-system-for-write ediff-temp-file-mode)
    (only (schemacs vc ediff-diff) ediff-whitespace
          *ediff-unique-buffer-name-function* *ediff-make-temp-file-function*
          *ediff-get-diff-posn-function*
          *ediff-empty-diff-region-p-function*
          *ediff-whitespace-diff-region-p-function*
          *ediff-make-bullet-proof-overlay-function*)
    (only (schemacs simple) *this-command*))
  (export ediff-empty-diff-region-p ediff-whitespace-diff-region-p
          ediff-get-region-contents ediff-get-diff-posn
          ediff-make-bullet-proof-overlay ediff-read-file-name
          ediff-make-temp-file ediff-unique-buffer-name)
  (begin

    (define (%ediff-this-command-name)
      ;; Emacs prints `this-command`, a symbol; here it is the command's
      ;; procedure, and its name is the nearest thing to the symbol.
      (let ((c (*this-command*)))
        (cond ((not c) #f)
              ((procedure? c) (or (procedure-name c) c))
              (else c))))

    (define (%ediff-pos-or-marker x)
      ;; `number-or-marker-p' with the marker's position read out.
      (cond ((number? x) x)
            ((markerp x) (marker-position x))
            (else x)))

    (define (ediff-empty-diff-region-p n buf-type)
      (if (eq? buf-type 'C)
          (or (not (ediff-3way-comparison-job-value))
              (= (ediff-get-diff-posn 'C 'beg n)
                 (ediff-get-diff-posn 'C 'end n)))
          (= (ediff-get-diff-posn buf-type 'beg n)
             (ediff-get-diff-posn buf-type 'end n))))

    ;; Test if diff region is white space only.
    ;; If 2-way job and buf-type = C, then returns t.
    (define (ediff-whitespace-diff-region-p n buf-type)
      (or (and (eq? buf-type 'C) (not (ediff-3way-job-value)))
          (ediff-empty-diff-region-p n buf-type)
          (let ((beg (ediff-get-diff-posn buf-type 'beg n))
                (end (ediff-get-diff-posn buf-type 'end n)))
            (ediff-with-current-buffer
                (ediff-get-buffer buf-type)
              (lambda ()
                (save-excursion
                  (goto-char beg)
                  (skip-chars-forward (ediff-whitespace))
                  (>= (point) end)))))))

    (define (ediff-get-region-contents n buf-type ctrl-buf . rest)
      (let ((start (and (pair? rest) (car rest)))
            (end (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (ediff-with-current-buffer
            (ediff-with-current-buffer
                ctrl-buf
              (lambda () (ediff-get-buffer buf-type)))
          (lambda ()
            (buffer-substring
             (or start (ediff-get-diff-posn buf-type 'beg n ctrl-buf))
             (or end (ediff-get-diff-posn buf-type 'end n ctrl-buf)))))))

    ;; Returns positions of difference sectors in the BUF-TYPE buffer.
    ;; BUF-TYPE should be a symbol -- `A', `B', or `C'. POS is either
    ;; `beg' or `end'.
    ;;
    ;; The optional argument N says which difference (default:
    ;; `ediff-current-difference'). N is the internal difference number
    ;; (1- what the user sees). The optional argument CONTROL-BUF says
    ;; which control buffer is in effect in case it is not the current
    ;; buffer.
    (define (ediff-get-diff-posn buf-type pos . rest)
      (let ((n (and (pair? rest) (car rest)))
            (control-buf (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (diff-overlay #f))
        (or control-buf
            (set! control-buf (current-buffer)))

        (ediff-with-current-buffer
            control-buf
          (lambda ()
            (or n (set! n (ediff-current-difference)))
            (if (or (< n 0) (>= n (ediff-number-of-differences)))
                (if (> (ediff-number-of-differences) 0)
                    (error (format ediff-BAD-DIFF-NUMBER
                                   (%ediff-this-command-name)
                                   (+ 1 n)
                                   (ediff-number-of-differences)))
                    (error ediff-NO-DIFFERENCES)))
            (set! diff-overlay (ediff-get-diff-overlay n buf-type))))
        (if (not (ediff-buffer-live-p (overlay-buffer diff-overlay)))
            (error ediff-KILLED-VITAL-BUFFER))
        (if (eq? pos 'beg)
            (ediff-overlay-start diff-overlay)
            (ediff-overlay-end diff-overlay))))

    (define (ediff-make-bullet-proof-overlay beg end buff)
      (if (ediff-buffer-live-p buff)
          (let ((overl #f))
            (ediff-with-current-buffer
                buff
              (lambda ()
                ;; The C `eval's a non-number BEG/END; there is no
                ;; Elisp `eval' here, so numbers and markers are taken
                ;; and anything else signals (the header).
                (set! beg (%ediff-pos-or-marker beg))
                (set! end (%ediff-pos-or-marker end))
                (or (number? beg) (error "ediff-make-bullet-proof-overlay: BEG is not a position"))
                (or (number? end) (error "ediff-make-bullet-proof-overlay: END is not a position"))
                ;; advance front and rear of the overlay
                (set! overl (make-overlay beg end buff #f #t))
                ;; never detach
                (ediff-overlay-put overl 'evaporate #f)
                (ediff-overlay-put overl 'ediff-diff-num 0)
                overl)))
          #f))

    (define (ediff-read-file-name prompt default-dir default-file . rest)
      (let ((no-dirs (and (pair? rest) (car rest))))
        ;; hack default-dir if it is not set
        (set! default-dir
              (file-name-as-directory
               (ediff-abbreviate-file-name
                (expand-file-name (or default-dir
                                      (and default-file
                                           (file-name-directory default-file))
                                      (default-directory))))))

        ;; strip the directory from default-file
        (if default-file
            (set! default-file (file-name-nondirectory default-file)))
        (if (string=? default-file "")
            (set! default-file #f))

        (let ((f (read-file-name
                  (format-prompt prompt (or default-file default-dir))
                  default-dir
                  (or default-file default-dir)
                  #t                     ; must match, no-confirm
                  (if default-file (file-name-directory default-file)))))
          (set! f (expand-file-name f default-dir))
          ;; If user entered a directory name, expand the default file
          ;; in that directory. This allows the user to enter a
          ;; directory name for the B-file and diff against the
          ;; default-file in that directory instead of a DIRED listing!
          (if (and (file-directory-p f) default-file)
              (set! f (expand-file-name (file-name-nondirectory default-file)
                                        f)))
          (if (and no-dirs (file-directory-p f))
              (user-error "File %s is a directory" f))
          f)))

    ;; If PREFIX is given, then it is used as a prefix for the temp file
    ;; name. Otherwise, `ediff' is used. If FILE is given, use this file
    ;; and don't create a new one. Also, save buffer from START to END
    ;; in the file. START defaults to (point-min), END to (point-max).
    (define (ediff-make-temp-file buff . rest)
      (let* ((prefix (and (pair? rest) (car rest)))
             (given-file (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (start (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                         (car (cddr rest))))
             (end (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (cadr (cddr rest))))
             (p (convert-standard-filename (or prefix "ediff")))
             (f #f))
        (set! f (concat (temporary-file-directory) p))
        ;; The C's `find-file-name-handler' and `msdos-long-file-names'
        ;; arms have no counterpart; `short-p' is `p' here.
        (set! f (cond
                 (given-file given-file)
                 (prefix (make-temp-file f))
                 (else (make-temp-file
                        (concat (temporary-file-directory) p)))))
        ;; create the file
        (ediff-with-current-buffer
            buff
          (lambda ()
            (parameterize
                ((*coding-system-for-write*
                  (let ((cs (ediff-coding-system-for-write)))
                    ;; `emacs-internal' means "the bytes exactly"; iconv
                    ;; has no such codec, and `no-conversion' is the
                    ;; stand-in (the header).
                    (if (eq? cs 'emacs-internal) 'no-conversion cs))))
              (write-region (if start start (point-min))
                            (if end end (point-max))
                            f
                            #f          ; don't append---erase
                            'no-message))))
        (set-file-modes f (ediff-temp-file-mode))
        (expand-file-name f)))

    (define (ediff-unique-buffer-name prefix suffix)
      (if (not (get-buffer (concat prefix suffix)))
          (concat prefix suffix)
          (let ((n 2))
            (while-e (get-buffer (format "%s<%d>%s" prefix n suffix))
              (set! n (+ 1 n)))
            (format "%s<%d>%s" prefix n suffix))))

    ;; The seams this tranche fills for the libraries below it.
    (*ediff-unique-buffer-name-function* ediff-unique-buffer-name)
    (*ediff-make-temp-file-function* ediff-make-temp-file)
    (*ediff-get-diff-posn-function* ediff-get-diff-posn)
    (*ediff-empty-diff-region-p-function* ediff-empty-diff-region-p)
    (*ediff-whitespace-diff-region-p-function* ediff-whitespace-diff-region-p)
    (*ediff-make-bullet-proof-overlay-function*
     ediff-make-bullet-proof-overlay)))
