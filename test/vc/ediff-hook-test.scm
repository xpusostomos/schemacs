;; Tests for `(schemacs vc ediff-hook)': the four Ediff menu keymaps
;; and their items, and the three keys menu-bar.scm's Tools menu
;; carries.
;;
;; Every expectation was measured on Emacs 31.1 with
;; `(require 'ediff-hook)' first, by reading each menu's items with
;; `map-keymap'; the lists here are Emacs's own order with the items
;; whose commands this tree lacks removed (see the library's header).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-hook)
       menu-bar-ediff-menu menu-bar-ediff-merge-menu
       menu-bar-epatch-menu menu-bar-ediff-misc-menu)
 (only (schemacs menu-bar) menu-bar-tools-menu)
 (only (schemacs keymap) map-keymap))

(test-begin "schemacs_vc_ediff_hook")

(define (item-labels keymap)
  ;; The label of every item: `(menu-item LABEL ...)'s second element,
  ;; or "--" for the separator (`menu-bar-separator`), which the
  ;; keymaps hold as the string list `("--")`.
  (let ((acc '()))
    (map-keymap (lambda (key value)
                  (set! acc
                        (cons (cond ((and (pair? value)
                                          (eq? (car value) 'menu-item))
                                     (cadr value))
                                    ((and (pair? value) (string? (car value)))
                                     "--")
                                    (else value))
                              acc)))
                keymap)
    (reverse acc)))

(test-equal "the Compare menu lists Emacs's items in its order"
  '("Two Files..." "Two Buffers..." "Three Files..." "Three Buffers..."
    "--" "File with Revision..."
    "--" "Regions Word-by-word..." "Regions Line-by-line..."
    "--" "Windows Word-by-word..." "Windows Line-by-line..."
    "--" "Ediff Miscellanea")
  (item-labels menu-bar-ediff-menu))

(test-equal "the Merge menu lists Emacs's items in its order"
  '("Files..." "Files with Ancestor..." "Buffers..." "Buffers with Ancestor..."
    "--" "Revisions..." "Revisions with Ancestor...")
  (item-labels menu-bar-ediff-merge-menu))

(test-equal "the Apply Patch menu lists its two items"
  '("To a File..." "To a Buffer...")
  (item-labels menu-bar-epatch-menu))

(test-equal "the Miscellanea menu lists Emacs's items in its order"
  '("Customize Ediff" "List Ediff Sessions" "Use separate control buffer frame")
  (item-labels menu-bar-ediff-misc-menu))

;; The Tools menu carries the three Ediff entries and their separator,
;; in Emacs's relative order (its iteration order is the display order).
(define %tools-keys
  (let ((acc '()))
    (map-keymap (lambda (key value) (set! acc (cons key acc)))
                menu-bar-tools-menu)
    (reverse acc)))

(test-equal "the Tools menu carries the Ediff group after Shell Commands"
  '(shell-commands compile project-compile project
    compare ediff-merge epatch separator-compare)
  %tools-keys)

(test-end "schemacs_vc_ediff_hook")
