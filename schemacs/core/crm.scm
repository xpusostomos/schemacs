;; crm.el --- read multiple strings with completion.
;;
;; This library is a port of `lisp/emacs-lisp/crm.el' from GNU Emacs 31.1,
;; in the file's order and with its docstrings. `completing-read-multiple'
;; is `completing-read' with the one difference that the typed answer is
;; split on `crm-separator' and each element is completed on its own.
;;
;; **The three "buffer-local" settings are parameters here.** GNU Emacs's
;; `completing-read-multiple' names a setup hook that `setq-local's
;; `completion-no-auto-exit' and `crm-completion-table' in the minibuffer
;; buffer and gives that buffer `use-local-map' with a crm map. This tree
;; has no per-buffer binding for a parameter, so the two values are bound
;; with `parameterize' around the whole `completing-read' call - the extent
;; of the read itself, which is the whole of what Emacs's buffer-locals
;; cover - and only the keymap is set through the setup hook (`use-local-map'
;; writes the minibuffer buffer's keymap, which its read consults). Named
;; departure: a caller that inspects the minibuffer's own buffer-local
;; `crm-completion-table' would not find it.
;;
;; Not carried, each named at its use: the `inherit-input-method' argument
;; (there are no input methods here), Emacs's `minibuffer-visible-completions'
;; arrow-key composition, and `completion-table-with-context''s obarray arm
;; (see that function).

(define-library (schemacs core crm)
  (export *crm-separator* crm-default-separator
          *crm-prompt*
          crm-local-completion-map crm-local-must-match-map
          *crm-local-completion-map* *crm-local-must-match-map*
          *crm-completion-table*
          crm--collection-fn crm--current-element
          crm--completion-command
          crm-completion-help crm-complete crm-complete-word
          crm-complete-and-exit
          completing-read-multiple %crm-read)
  (import (scheme base)
          (only (guile) format)
          (only (schemacs fns) concat)
          (only (schemacs subr) split-string string-replace)
          (only (schemacs core byte-run)
                define-obsolete-variable-alias)
          (only (schemacs custom) define-custom)
          (only (schemacs command) define-command)
          (only (schemacs keymap) defvar-keymap)
          (only (schemacs buffer) use-local-map buffer-local-value current-buffer)
          (only (schemacs editfns) propertize goto-char point-max eobp
                save-excursion)
          (only (schemacs marker) copy-marker)
          (only (schemacs search) string-match match-end match-beginning
                re-search-backward re-search-forward looking-at)
          (only (schemacs textprop) get-text-property)
          (only (schemacs format-spec) format-spec)
          (only (schemacs minibuffer)
                completing-read minibuffer-prompt-end
                minibuffer-completion-help minibuffer-choose-completion
                completion--selected-candidate
                completion-complete-and-exit
                completion-in-region completion-in-region--single-word
                minibuffer-with-setup-hook
                *minibuffer-completion-table*
                *minibuffer-completion-predicate*
                *completion-no-auto-exit*
                completion-table-with-context
                minibuffer-visible-completions--maybe-compose-map
                exit-minibuffer list-ref-or
                minibuffer-local-completion-map
                minibuffer-local-must-match-map))
  (begin

    (define *crm-separator*
      (make-parameter
       (propertize "[ \t]*,[ \t]*" 'separator ","
                   'description "comma-separated list")))
    ;; ^ GNU Emacs's `crm-separator' (`crm.el:82'). **A parameter**
    ;; because `magit-log-read-revs' `let`-binds it around a read; read
    ;; it with `(*crm-separator*)`. A user sets the global with
    ;; `(*crm-separator* VALUE)`, and a buffer-local override is the
    ;; minibuffer buffer's `crm-separator' slot (`.%crm-separator'`
    ;; reads that first), which is Emacs's `setq-local` use.
    ;; **Placement departure**: Emacs's `define-obsolete-variable-alias'
    ;; is the first form in `crm.el'; this tree's alias needs the target
    ;; binding to exist when the form runs, so it follows the definition.
    (define-obsolete-variable-alias crm-default-separator
      *crm-separator* "29.1")

    (define-custom *crm-prompt* "[%d] %p"
      "Prompt format for `completing-read-multiple'.
The prompt is formatted by `format-spec' with the keys %d, %s and %p
standing for the separator description, the separator itself and the
original prompt respectively."
      :type '(choice (const :tag "Original prompt" "%p")
                     (const :tag "Description and prompt" "[%d] %p")
                     (const :tag "Short CRM indication" "[CRM%s] %p")
                     (string :tag "Custom string"))
      :group 'minibuffer
      :version "31.1")

    (define (%crm-separator)
      ;; GNU Emacs's `crm-separator' is a `defvar' that a caller
      ;; `setq-local's in the minibuffer (`magit-read-range' does, to
      ;; read a range as one element). A buffer slot is read first here,
      ;; then the global value.
      (or (buffer-local-value (current-buffer) 'crm-separator #f)
          (*crm-separator*)))

    (define *crm-completion-table* (make-parameter #f))
    ;; ^ GNU Emacs's `crm-completion-table' (`crm.el:120'), which Emacs
    ;; makes buffer-local in the minibuffer; a parameter here for the
    ;; reason the header gives.

    ;; this function evolved from a posting by Stefan Monnier
    (define (crm--collection-fn string predicate flag)
      "Function used by `completing-read-multiple' to compute completion values.
The value of STRING is the string to be completed.

The value of PREDICATE is a function to filter possible matches, or
nil if none.

The value of FLAG is used to specify the type of completion operation.
A value of nil specifies `try-completion'.  A value of t specifies
`all-completions'.  A value of lambda specifies a test for an exact match.

For more information on STRING, PREDICATE, and FLAG, see the Elisp
Reference sections on \"Programmed Completion\" and \"Basic Completion
Functions\"."
      ;; `crm.el:126'. Emacs's `while' over the separator, as a named let.
      ;;--------------------------------------------------------------
      (let loop ((beg 0))
        (let ((m (string-match (%crm-separator) string beg)))
          (if m
              (loop (match-end 0))
              (completion-table-with-context
               (substring string 0 beg)
               (*crm-completion-table*)
               (substring string beg)
               predicate
               flag)))))

    (define (crm--current-element)
      "Parse the minibuffer to find the current element.
Return the element's boundaries as (START . END)."
      ;; `crm.el:149'.
      ;;--------------------------------------------------------------
      (let ((bob (minibuffer-prompt-end)))
        (cons (save-excursion
                (if (re-search-backward (%crm-separator) bob #t)
                    (match-end 0)
                    bob))
              (save-excursion
                (if (re-search-forward (%crm-separator) #f #t)
                    (match-beginning 0)
                    (point-max))))))

    (define-syntax crm--completion-command
      ;; `crm.el:160'. GNU Emacs's macro with BODY forms, so it is a
      ;; `syntax-rules' macro here.
      (syntax-rules ()
        ((_ beg end body ...)
         (let* ((crm--boundaries (crm--current-element))
                (beg (car crm--boundaries))
                (end (cdr crm--boundaries)))
           body ...))))

    (define-command (crm-completion-help)
      "Display a list of possible completions of the current minibuffer element."
      (interactive)
      (crm--completion-command beg end
        (minibuffer-completion-help beg end))
      #f)

    (define-command (crm-complete)
      "Complete the current element.
If no characters can be completed, display a list of possible completions.

Return t if the current element is now a valid match; otherwise return nil."
      (interactive)
      (crm--completion-command beg end
        (completion-in-region beg end
                              (*minibuffer-completion-table*)
                              (*minibuffer-completion-predicate*))))

    (define-command (crm-complete-word)
      "Complete the current element at most a single word.
Like `minibuffer-complete-word' but for `completing-read-multiple'."
      (interactive)
      (crm--completion-command beg end
        (completion-in-region--single-word beg end)))

    (define-command (crm-complete-and-exit no-exit)
      "Exit if all of the minibuffer elements are valid completions.
Otherwise, try to complete the minibuffer contents.
This behaves like `minibuffer-complete-and-exit' (which see),
adjusted for the presence of multiple elements."
      (interactive "P")
      ;; `crm.el:195'.
      ;;--------------------------------------------------------------
      (when (completion--selected-candidate)
        (minibuffer-choose-completion #t #t))
      (let ((doexit (not no-exit)))
        (goto-char (minibuffer-prompt-end))
        (let loop ()
          (when (and doexit
                     (crm--completion-command beg end
                       (let ((end (copy-marker end #t)))
                         (goto-char end)
                         (set! doexit #f)
                         (completion-complete-and-exit
                          beg end
                          (lambda () (set! doexit #t)))
                         (goto-char end)
                         (not (eobp))))
                     (looking-at (%crm-separator)))
            ;; "Skip to the next element."
            (goto-char (match-end 0))
            (loop)))
        (if doexit (exit-minibuffer))))

    (define *crm-local-completion-map* (make-parameter #f))
    (define *crm-local-must-match-map* (make-parameter #f))
    ;; ^ The two maps are **parameters**: `magit-log-read-revs'
    ;; `let`-binds `crm-local-completion-map` around a read, which is a
    ;; dynamic binding, so by this tree's rule it is a parameter and is
    ;; read as `(*crm-local-completion-map*)`. They are filled in after
    ;; the map forms below.
    ;;
    ;; **Placement departure**: Emacs defines the two maps before the
    ;; commands they remap (its keymaps hold symbols, resolved at a
    ;; keypress). A Scheme keymap holds the command *procedure*, so the
    ;; maps are made here, after every command they name.
    (defvar-keymap crm-local-completion-map
      ;; `crm.el:98'. The remap keys are Emacs's own string spellings;
      ;; `kbd` parses `<remap> <NAME>` to `#(remap NAME)`.
      :doc "Local keymap for minibuffer multiple input with completion.
Analog of `minibuffer-local-completion-map'."
      :parent minibuffer-local-completion-map
      "<remap> <minibuffer-complete>" crm-complete
      "<remap> <minibuffer-complete-word>" crm-complete-word
      "<remap> <minibuffer-completion-help>" crm-completion-help)

    (defvar-keymap crm-local-must-match-map
      ;; `crm.el:107'.
      :doc "Local keymap for minibuffer multiple input with exact match completion.
Analog of `minibuffer-local-must-match-map' for crm."
      :parent minibuffer-local-must-match-map
      "<remap> <minibuffer-complete>" crm-complete
      "<remap> <minibuffer-complete-word>" crm-complete-word
      "<remap> <minibuffer-completion-help>" crm-completion-help
      "<remap> <minibuffer-complete-and-exit>" crm-complete-and-exit)

    (*crm-local-completion-map* crm-local-completion-map)
    (*crm-local-must-match-map* crm-local-must-match-map)

    ;; superemulates behavior of completing_read in src/minibuf.c
    (define (%crm-read prompt table predicate require-match initial-input
                       hist def)
      ;; The read `completing-read-multiple' performs, answering
      ;; `(INPUT . ELEMENTS)'. **A representation departure**: Emacs's
      ;; Magit adapter obtains the raw INPUT by advising `split-string'
      ;; (`magit-base.el:670'); a Scheme function cannot be advised by
      ;; symbol, so the one read returns both and
      ;; `completing-read-multiple` answers the cdr.
      ;;--------------------------------------------------------------
      (let* ((map (if require-match
                      (*crm-local-must-match-map*)
                      (*crm-local-completion-map*)))
             (map (minibuffer-visible-completions--maybe-compose-map map))
             (input #f))
        (let* ((sep (or (get-text-property 0 'separator (*crm-separator*))
                        (string-replace "[ \t]*" "" (*crm-separator*))))
               (desc (or (get-text-property 0 'description (*crm-separator*))
                         (concat "list separated by " sep)))
               (crm-prompt (format-spec (*crm-prompt*)
                                        (list (cons #\s sep)
                                              (cons #\d desc)
                                              (cons #\p prompt)))))
          (parameterize ((*crm-completion-table* table)
                         (*completion-no-auto-exit* #t))
            (minibuffer-with-setup-hook
             (lambda () (use-local-map map))
             (lambda ()
               (set! input
                     (completing-read crm-prompt
                                      crm--collection-fn
                                      predicate require-match
                                      initial-input hist def))))))
        ;; "Remove empty strings in the list of read strings."
        (cons input (split-string input (*crm-separator*) #t))))

    (define (completing-read-multiple prompt table . args)
      "Read multiple strings in the minibuffer, with completion.
The arguments are the same as those of `completing-read'.
\\<crm-local-completion-map>
Input multiple strings by separating each one with a string that
matches the regexp `crm-separator'.  For example, if the separator
regexp is \",\", entering \"alice,bob,eve\" specifies the strings
\"alice\", \"bob\", and \"eve\".

We refer to contiguous strings of non-separator-characters as
\"elements\".  In this example there are three elements.

Completion is available on a per-element basis.  For example, if the
contents of the minibuffer are \"alice,bob,eve\" and point is between
\"l\" and \"i\", pressing \\[minibuffer-complete] operates on the element \"alice\".

This function returns a list of the strings that were read,
with empty strings removed."
      ;; `crm.el:222'. INHERIT-INPUT-METHOD is accepted by position and
      ;; ignored - there are no input methods here.
      ;;--------------------------------------------------------------
      (let ((predicate (list-ref-or args 0 #f))
            (require-match (list-ref-or args 1 #f))
            (initial-input (list-ref-or args 2 #f))
            (hist (list-ref-or args 3 #f))
            (def (list-ref-or args 4 #f)))
        (cdr (%crm-read prompt table predicate require-match initial-input
                        hist def))))

  ))
