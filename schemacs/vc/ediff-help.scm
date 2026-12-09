(define-library (schemacs vc ediff-help)
  ;; GNU Emacs's `lisp/vc/ediff-help.el' (Emacs 31.1), ported whole.
  ;;
  ;; **Representation notes**: the C's `ediff-defvar-local` variables are
  ;; the tree's buffer-local accessor pairs, the macro repeated from
  ;; `ediff-init' (see its header); `ediff-use-long-help-message` is a
  ;; defcustom read by calling it; `ediff-documentation` is `ediff.el`'s,
  ;; which cannot be imported back into this library, so the call goes
  ;; through `*ediff-documentation-function*` and `ediff.scm` installs
  ;; the real one as it loads.
  (import
    (scheme base)
    (only (guile) parameterize syntax unsyntax quasisyntax syntax-case
          datum->syntax syntax->datum)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs custom) define-custom)
    (only (schemacs cus-edit) customize-group)
    (only (schemacs keymap) defvar-keymap)
    (only (schemacs symbol-props) put)
    (only (schemacs command) define-command *last-command-event*)
    (only (schemacs buffer) current-buffer *current-buffer*
          buffer-local-value set-buffer-local-value! with-current-buffer
          make-overlay overlays-at overlay-get)
    (only (schemacs editfns) point point-min point-max goto-char
          buffer-substring insert forward-line save-excursion)
    (only (schemacs cmds) end-of-line beginning-of-line)
    (only (schemacs indentc) current-column)
    (only (schemacs search) re-search-forward match-beginning match-end)
    (only (schemacs subr) user-error run-hooks)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs frame) selected-window window-body-width)
    (only (schemacs vc ediff-init)
          ediff-overlay-put ediff-barf-if-not-control-buffer
          ediff-event-point ediff-word-mode ediff-narrow-job ediff-merge-job
          ediff-diff3-job ediff-multiframe-setup-p ediff-display-help-hook))
  (export
   ediff-long-help-message-head ediff-long-help-message-tail
   ediff-long-help-message-compare3 ediff-long-help-message-compare2
   ediff-long-help-message-narrow2 ediff-long-help-message-word-mode
   ediff-long-help-message-merge
   ediff-long-help-message set!ediff-long-help-message
   ediff-brief-message-string
   ediff-brief-help-message set!ediff-brief-help-message
   ediff-brief-help-message-function set!ediff-brief-help-message-function
   ediff-long-help-message-function set!ediff-long-help-message-function
   ediff-use-long-help-message
   ediff-help-message set!ediff-help-message
   ediff-help-region-map ediff-set-help-overlays
   ediff-help-for-quick-help ediff-help-message-line-length
   ediff-indent-help-message ediff-set-help-message ediff-customize
   *ediff-documentation-function*)
  (begin

    (define-syntax ediff-defvar-local
      ;; The tree's `defvar-local`, repeated (the ediff-init header
      ;; explains why each library carries its own).
      (lambda (stx)
        (syntax-case stx ()
          ((_ name val)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name) . %buffer-arg)
                  (buffer-local-value
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key #,(syntax val)))
                (define (#,setter value . %buffer-arg)
                  (set-buffer-local-value!
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key value))
                (put #,key 'permanent-local #t))))))))

    ;; Help messages
    (define ediff-long-help-message-head "\
    Move around      |      Toggle features      |        Manipulate
=====================|===========================|=============================")
    (define ediff-long-help-message-tail "\
=====================|===========================|=============================
    R -show registry |     = -compare regions    |  M   -show session group
    D -diff output   |     E -browse Ediff manual|  G   -send bug report
    i -status info   |     ? -help off           |  z/q -suspend/quit
-------------------------------------------------------------------------------
For help on a specific command:  Click Button 2 over it; or
              			 Put the cursor over it and type RET.")

    (define ediff-long-help-message-compare3 "\n\
p,DEL -previous diff |     | -vert/horiz split   | xy -copy buf X's region to Y
n,SPC -next diff     |     h -highlighting       | rx -restore buf X's old diff
    j -jump to diff  |     @ -auto-refinement    |  * -refine current region
   gx -goto X's point|    ## -ignore whitespace  |  ! -update diff regions
  C-l -recenter      |    #c -ignore case        |
  v/V -scroll up/dn  | #f/#h -focus/hide regions | wx -save buf X
  </> -scroll lt/rt  |     X -read-only in buf X | wd -save diff output
    ~ -rotate buffers|     m -wide display       |
")

    (define ediff-long-help-message-compare2 "\n\
p,DEL -previous diff |     | -vert/horiz split   |a/b -copy A/B's region to B/A
n,SPC -next diff     |     h -highlighting       | rx -restore buf X's old diff
    j -jump to diff  |     @ -auto-refinement    |  * -refine current region
   gx -goto X's point|    ## -ignore whitespace  |  ! -update diff regions
  C-l -recenter      |    #c -ignore case        |
  v/V -scroll up/dn  | #f/#h -focus/hide regions | wx -save buf X
  </> -scroll lt/rt  |     X -read-only in buf X | wd -save diff output
    ~ -swap variants |     m -wide display       |
")

    (define ediff-long-help-message-narrow2 "\n\
p,DEL -previous diff |     | -vert/horiz split   |a/b -copy A/B's region to B/A
n,SPC -next diff     |     h -highlighting       | rx -restore buf X's old diff
    j -jump to diff  |     @ -auto-refinement    |  * -refine current region
   gx -goto X's point|    ## -ignore whitespace  |  ! -update diff regions
  C-l -recenter      |    #c -ignore case        |  % -narrow/widen buffs
  v/V -scroll up/dn  | #f/#h -focus/hide regions | wx -save buf X
  </> -scroll lt/rt  |     X -read-only in buf X | wd -save diff output
    ~ -swap variants |     m -wide display       |
")

    (define ediff-long-help-message-word-mode "\n\
p,DEL -previous diff |     | -vert/horiz split   | xy -copy buf X's region to Y
n,SPC -next diff     |     h -highlighting       | rx -restore buf X's old diff
    j -jump to diff  |                           |
   gx -goto X's point|    % -narrow/widen buffs  |  ! -recompute diffs
  C-l -recenter      |    #c -ignore case        |
  v/V -scroll up/dn  | #f/#h -focus/hide regions | wx -save buf X
  </> -scroll lt/rt  |     X -read-only in buf X | wd -save diff output
    ~ -swap variants |     m -wide display       |
")

    (define ediff-long-help-message-merge "\n\
p,DEL -previous diff |     | -vert/horiz split   |  x -copy buf X's region to C
n,SPC -next diff     |     h -highlighting       |  r -restore buf C's old diff
    j -jump to diff  |     @ -auto-refinement    |  * -refine current region
   gx -goto X's point|    ## -ignore whitespace  |  ! -update diff regions
  C-l -recenter      | #f/#h -focus/hide regions |  + -combine diff regions
  v/V -scroll up/dn  |     X -read-only in buf X | wx -save buf X
  </> -scroll lt/rt  |     m -wide display       | wd -save diff output
    ~ -swap variants |     s -shrink window C    |  / -show/hide ancestor buff
                     |  $$ -show clashes only    |  & -merge w/new default
                     |  $* -skip changed regions |
")

    ;; The actual long help message.
    (ediff-defvar-local ediff-long-help-message "")

    (define ediff-brief-message-string " Type ? for help")

    (ediff-defvar-local ediff-brief-help-message "")
    (ediff-defvar-local ediff-brief-help-message-function #f)
    (ediff-defvar-local ediff-long-help-message-function #f)

    (define-custom ediff-use-long-help-message #f
      "If t, Ediff displays a long help message.  Short help message otherwise."
      :type 'boolean :group 'ediff-window)

    (ediff-defvar-local ediff-help-message "")

    ;; The keymap that defines clicks over the quick help regions.
    (defvar-keymap ediff-help-region-map
      "<mouse-2>" 'ediff-help-for-quick-help)

    (define (ediff-set-help-overlays)
      ;; Runs in the control buffer.
      (goto-char (point-min))
      (let ((overl #f) (beg #f) (end #f) (cmd #f))
        (while-e (re-search-forward " *\\([^ \\t\\n|]+\\||\\) +-[^|\\n]+" #f 'noerror)
          (set! beg (match-beginning 1))
          (set! end (match-end 0))
          (set! cmd (buffer-substring (match-beginning 1) (match-end 1)))
          (set! overl (make-overlay beg end))
          (ediff-overlay-put overl 'mouse-face 'highlight)
          (ediff-overlay-put overl 'ediff-help-info cmd))))

    (define *ediff-documentation-function*
      ;; `ediff.el`'s `ediff-documentation`, which cannot be imported
      ;; here (ediff.el is above this library); ediff.scm installs it.
      (make-parameter
       (lambda args
         (error "ediff-documentation is not available: (schemacs vc ediff) is not loaded"))))

    (define-command (ediff-help-for-quick-help)
      "Explain Ediff commands in more detail."
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (let ((pos (ediff-event-point (*last-command-event*)))
            (cmd #f))
        (set! cmd (car (map (lambda (elt)
                            (overlay-get elt 'ediff-help-info))
                          (overlays-at pos))))
        (if (not (string? cmd))
            (user-error "Hmm...  I don't see an Ediff command around here..."))
        ((*ediff-documentation-function*) "Quick Help Commands")
        (let ((case-fold-search #f))
          (cond
           ((string=? cmd "?") (re-search-forward "^['`‘]\\?['’]"))
           ((string=? cmd "G") (re-search-forward "^['`‘]G['’]"))
           ((string=? cmd "E") (re-search-forward "^['`‘]E['’]"))
           ((string=? cmd "wd") (re-search-forward "^['`‘]wd['’]"))
           ((string=? cmd "wx") (re-search-forward "^['`‘]wa['’]"))
           ((string=? cmd "a/b") (re-search-forward "^['`‘]a['’]"))
           ((string=? cmd "x") (re-search-forward "^['`‘]a['’]"))
           ((string=? cmd "xy") (re-search-forward "^['`‘]ab['’]"))
           ((string=? cmd "p,DEL") (re-search-forward "^['`‘]p['’]"))
           ((string=? cmd "n,SPC") (re-search-forward "^['`‘]n['’]"))
           ((string=? cmd "j") (re-search-forward "^['`‘]j['’]"))
           ((string=? cmd "gx") (re-search-forward "^['`‘]ga['’]"))
           ((string=? cmd "!") (re-search-forward "^['`‘]!['’]"))
           ((string=? cmd "*") (re-search-forward "^['`‘]\\*['’]"))
           ((string=? cmd "m") (re-search-forward "^['`‘]m['’]"))
           ((string=? cmd "|") (re-search-forward "^['`‘]|['’]"))
           ((string=? cmd "@") (re-search-forward "^['`‘]@['’]"))
           ((string=? cmd "h") (re-search-forward "^['`‘]h['’]"))
           ((string=? cmd "r") (re-search-forward "^['`‘]r['’]"))
           ((string=? cmd "rx") (re-search-forward "^['`‘]ra['’]"))
           ((string=? cmd "##") (re-search-forward "^['`‘]##['’]"))
           ((string=? cmd "#c") (re-search-forward "^['`‘]#c['’]"))
           ((string=? cmd "#f/#h") (re-search-forward "^['`‘]#f['’]"))
           ((string=? cmd "X") (re-search-forward "^['`‘]A['’]"))
           ((string=? cmd "v/V") (re-search-forward "^['`‘]v['’]"))
           ((string=? cmd "</>") (re-search-forward "^['`‘]<['’]"))
           ((string=? cmd "~") (re-search-forward "^['`‘]~['’]"))
           ((string=? cmd "i") (re-search-forward "^['`‘]i['’]"))
           ((string=? cmd "D") (re-search-forward "^['`‘]D['’]"))
           ((string=? cmd "R") (re-search-forward "^['`‘]R['’]"))
           ((string=? cmd "M") (re-search-forward "^['`‘]M['’]"))
           ((string=? cmd "z/q") (re-search-forward "^['`‘]z['’]"))
           ((string=? cmd "%") (re-search-forward "^['`‘]%['’]"))
           ((string=? cmd "C-l") (re-search-forward "^['`‘]C-l['’]"))
           ((string=? cmd "$$") (re-search-forward "^['`‘]\\$\\$['’]"))
           ((string=? cmd "$*") (re-search-forward "^['`‘]\\$\\*['’]"))
           ((string=? cmd "/") (re-search-forward "^['`‘]/['’]"))
           ((string=? cmd "&") (re-search-forward "^['`‘]&['’]"))
           ((string=? cmd "s") (re-search-forward "^['`‘]s['’]"))
           ((string=? cmd "+") (re-search-forward "^['`‘]\\+['’]"))
           ((string=? cmd "=") (re-search-forward "^['`‘]=['’]"))
           (else
            (user-error
             (substitute-command-keys
              "Undocumented command! Type \\`G' in Ediff Control Panel to drop a note to the Ediff maintainer")))))));

    (define (ediff-help-message-line-length)
      ;; Assuming we are in the control window, calculate the length of
      ;; the first line in the help message.
      (save-excursion
        (goto-char (point-min))
        (if (ediff-use-long-help-message)
            (forward-line 1))
        (end-of-line)
        (current-column)))

    (define (ediff-indent-help-message)
      (let* ((shift (quotient (max 0 (- (window-body-width (selected-window))
                                        (ediff-help-message-line-length)))
                              2))
             (str (make-string shift #\space)))
        (save-excursion
          (goto-char (point-min))
          (while-e (< (point) (point-max))
            (insert str)
            (beginning-of-line)
            (forward-line 1)))))

    (define (ediff-set-help-message)
      ;; Compose the help message as a string.
      (set!ediff-long-help-message
       (cond ((and (ediff-long-help-message-function)
                   (procedure? (ediff-long-help-message-function)))
              ((ediff-long-help-message-function)))
             ((ediff-word-mode)
              (string-append ediff-long-help-message-head
                             ediff-long-help-message-word-mode
                             ediff-long-help-message-tail))
             ((ediff-narrow-job)
              (string-append ediff-long-help-message-head
                             ediff-long-help-message-narrow2
                             ediff-long-help-message-tail))
             ((ediff-merge-job)
              (string-append ediff-long-help-message-head
                             ediff-long-help-message-merge
                             ediff-long-help-message-tail))
             ((ediff-diff3-job)
              (string-append ediff-long-help-message-head
                             ediff-long-help-message-compare3
                             ediff-long-help-message-tail))
             (else
              (string-append ediff-long-help-message-head
                             ediff-long-help-message-compare2
                             ediff-long-help-message-tail))))
      (set!ediff-brief-help-message
       (cond ((and (ediff-brief-help-message-function)
                   (procedure? (ediff-brief-help-message-function)))
              ((ediff-brief-help-message-function)))
             ((string? (ediff-brief-help-message-function))
              (ediff-brief-help-message-function))
             ((ediff-multiframe-setup-p) ediff-brief-message-string)
             (else ediff-brief-message-string)))
      (set!ediff-help-message (if (ediff-use-long-help-message)
                                  (ediff-long-help-message)
                                  (ediff-brief-help-message)))
      (run-hooks ediff-display-help-hook))

    (define-command (ediff-customize)
      (interactive '())
      (customize-group "ediff"))

  ))
