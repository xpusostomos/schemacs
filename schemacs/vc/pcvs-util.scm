(define-library (schemacs vc pcvs-util)
  ;; This library mirrors GNU Emacs's `lisp/vc/pcvs-util.el' as far as
  ;; `log-edit.el' needs it: `cvs-bury-buffer' and `cvs-insert-strings'.
  ;;
  ;; **What is not carried, and why.** The rest of the file is the
  ;; pcl-cvs user interface's support machinery - `cvs-qtypedesc' and
  ;; `cvs-flags' (two `cl-defstruct's built on `symbol-value' and
  ;; `setf' places), their define/lookup/set functions, and the
  ;; mode-line and interactive-flag helpers. No pcl-cvs mode is ported
  ;; here, so none of it has a caller; when pcl-cvs is ported it comes
  ;; with these. Named here so the omission is a decision on the
  ;; record rather than a discovery later.
  ;;
  ;; **The `tab-width` departure** in `cvs-insert-strings`: Emacs sets
  ;; the buffer-local `tab-width`, and this tree's `tab-width` is a
  ;; parameter with no buffer-local half yet, so the slot is written
  ;; (the value is kept for a later reader) but the display still
  ;; measures tabs with the global width. See DEPARTURES.md.

  (import
    (scheme base)
    (only (schemacs buffer)
          current-buffer with-current-buffer bury-buffer
          save-current-buffer set-buffer-local-value!)
    (only (schemacs editfns)
          point bolp insert)
    (only (schemacs indentc) current-column)
    (only (schemacs cmds) delete-char)
    (only (schemacs frame)
          selected-window window-buffer window-dedicated-p select-window
          window-body-width)
    (only (schemacs window)
          delete-window get-buffer-window)
    (only (schemacs fns)
          %length))

  (export cvs-bury-buffer cvs-insert-strings)

  (begin

    (define (cvs-bury-buffer buf . mainbuf-arg)
      ;; GNU Emacs's `cvs-bury-buffer' (`pcvs-util.el:77'): "Hide the
      ;; buffer BUF that was temporarily popped up. BUF is assumed to be
      ;; a temporary buffer used from the buffer MAINBUF."
      ;;
      ;; The C's dedicated-window arm falls back to iconifying the
      ;; frame; this tree has no iconification, so a failed
      ;; `delete-window` leaves the window alone (the `guard` answers
      ;; #f). Named departure.
      ;;--------------------------------------------------------------
      (let ((mainbuf (if (pair? mainbuf-arg) (car mainbuf-arg) #f)))
        (save-current-buffer
         (lambda ()
           (let ((win (if (eq? buf (window-buffer (selected-window)))
                          (selected-window)
                          (get-buffer-window buf #t))))
             (when win
               (if (window-dedicated-p win)
                   (guard (e (#t #f))
                     (delete-window win)))))))
        (with-current-buffer buf
          (bury-buffer (if (and (eq? buf (window-buffer (selected-window)))
                                (not (window-dedicated-p (selected-window))))
                           #f
                           buf)))
        (when mainbuf
          (let ((mainwin (or (get-buffer-window mainbuf)
                             (get-buffer-window mainbuf 'visible))))
            (when mainwin (select-window mainwin #f))))))

    (define (cvs-insert-strings strings)
      ;; GNU Emacs's `cvs-insert-strings' (`pcvs-util.el:127'):
      ;; "Insert a list of STRINGS into the current buffer. Uses
      ;; columns to keep the listing readable but compact."
      ;;
      ;; `setq tab-width` is Emacs's buffer-local write; here the slot
      ;; is written for a later reader, and the insertion's own `bolp'
      ;; and `current-column` reads see the global width (the header's
      ;; departure).
      ;;--------------------------------------------------------------
      (when (pair? strings)
        (let* ((length (apply max (map (lambda (s) (%length s)) strings)))
               (wwidth (- (window-body-width (selected-window)) 1))
               (columns (min
                         ;; At least 2 columns; at least 2 spaces between columns.
                         (max 2 (quotient wwidth (+ 2 length)))
                         ;; Don't allocate more columns than we can fill.
                         ;; Windows can't show less than 3 lines anyway.
                         (max 1 (quotient (%length strings) 2))))
               (colwidth (quotient wwidth columns)))
          ;; Use tab-width rather than indent-to.
          (set-buffer-local-value! (current-buffer) 'tab-width colwidth)
          ;; The insertion should be "sensible" no matter what choices were made.
          (for-each
           (lambda (str)
             (unless (bolp)
               (insert " \t")
               (when (< wwidth (+ (max colwidth (%length str)) (current-column)))
                 (delete-char -2) (insert "\n")))
             (insert str))
           strings))))

    ))
