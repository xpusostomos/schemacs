(define-library (schemacs tabify)
  ;; GNU Emacs's `lisp/tabify.el', whole: "Commands to optimize spaces to
  ;; tabs or expand tabs to spaces in a region (`tabify' and
  ;; `untabify').  The variable tab-width does the obvious."
  ;;
  ;; This is the file `lpr.el` reaches for `untabify` - `print-region-1`
  ;; expands tabs before spooling - which is why it is ported now.

  (import
    (scheme base)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs editfns)
          delete-region goto-char narrow-to-region point point-max point-min
          region-beginning region-end save-excursion save-restriction)
    (only (schemacs cmds) beginning-of-line forward-char)
    (only (schemacs search) match-beginning re-search-forward search-forward)
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs indentc)
          current-column indent-to move-to-column indent-tabs-mode)
    ;; `tab-width' is the buffer's, as Emacs's `DEFVAR_PER_BUFFER' is -
    ;; the same slot `current-column' and `indent-to' read, so the
    ;; straddle test below and the columns it compares cannot disagree.
    (only (schemacs buffer) buffer-tab-width current-buffer call-with-buffer-local))

  (export untabify tabify tabify-regexp)

  (begin

    (define-command (untabify start end . rest)
      "Convert all tabs in region to multiple spaces, preserving columns.
If called interactively with prefix ARG, convert for the entire
buffer.

Called non-interactively, the region is specified by arguments
START and END, rather than by the position of point and mark.
The variable `tab-width' controls the spacing of tab stops."
      ;; `tabify.el:31`. REST holds the C's ARG, which only its
      ;; interactive spec consults (the whole-buffer choice).
      ;;--------------------------------------------------------------
      (interactive (if (current-prefix-arg)
                       (list (point-min) (point-max) (current-prefix-arg))
                       (list (region-beginning) (region-end) #f)))
      (let ((c (current-column)))
        (save-excursion
          (save-restriction
            (narrow-to-region (point-min) end)
            (goto-char start)
            (let loop ()
              (when (search-forward "\t" #f #t)  ; faster than re-search
                (forward-char -1)
                (let ((tab-beg (point))
                      (column #f))
                  (call-with-buffer-local
                   'indent-tabs-mode #f
                   (lambda ()
                     (skip-chars-forward "\t")
                     (set! column (current-column))
                     (delete-region tab-beg (point))
                     (indent-to column))))
                (loop)))))
        (move-to-column c)))

    (define tabify-regexp " [ \t]+")
    ;; ^ GNU Emacs's `tabify-regexp` (`tabify.el:58`): "Regexp matching
    ;; whitespace that tabify should consider." A plain variable, as the
    ;; C `defvar`s it.

    (define-command (tabify start end . rest)
      "Convert multiple spaces in region to tabs when possible.
A group of spaces is partially replaced by tabs
when this can be done without changing the column they end at.
If called interactively with prefix ARG, convert for the entire
buffer.

Called non-interactively, the region is specified by arguments
START and END, rather than by the position of point and mark.
The variable `tab-width' controls the spacing of tab stops."
      ;; `tabify.el:64`.
      ;;--------------------------------------------------------------
      (interactive (if (current-prefix-arg)
                       (list (point-min) (point-max) (current-prefix-arg))
                       (list (region-beginning) (region-end) #f)))
      (save-excursion
        (save-restriction
          ;; Include the beginning of the line in the narrowing
          ;; since otherwise it will throw off current-column.
          (goto-char start)
          (beginning-of-line)
          (narrow-to-region (point) end)
          (goto-char start)
          (call-with-buffer-local
           'indent-tabs-mode #t
           (lambda ()
             (let loop ()
               (when (re-search-forward tabify-regexp #f #t)
                 ;; The region between (match-beginning 0) and (match-end
                 ;; 0) is just spacing which we want to adjust to use TABs
                 ;; where possible.
                 (let ((end-col (current-column))
                       (beg-col (save-excursion
                                  (goto-char (match-beginning 0))
                                  (skip-chars-forward "\t")
                                  (current-column))))
                   (if (= (quotient end-col (buffer-tab-width (current-buffer)))
                          (quotient beg-col (buffer-tab-width (current-buffer))))
                       ;; The spacing does not straddle a TAB boundary:
                       ;; there is nothing to do.
                       #f
                       (begin
                         (delete-region (match-beginning 0) (point))
                         (indent-to end-col))))
                 (loop))))))))

    ))
