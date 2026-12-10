;; Tests for `(schemacs external magit magit-autoloads)': the part of
;; Emacs's generated `magit-autoloads.el' that binds Magit's global
;; keys before any of Magit is loaded.
;;
;; Emacs 31.1 with Magit 4.7.2 answers the same table when
;; `magit-maybe-define-global-key-bindings' is called with FORCE:
;; `C-x g' -> `magit-status', `C-x M-g' -> `magit-dispatch',
;; `C-c M-g' -> `magit-file-dispatch' (the `default' set), and the
;; `recommended' set uses `C-c g' and `C-c f' instead.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-autoloads)
       *magit-define-global-key-bindings*
       magit-maybe-define-global-key-bindings)
 (only (schemacs keymap) current-global-map lookup-key)
 (only (schemacs subr) kbd))

(test-begin "schemacs_external_magit_autoloads")

(test-assert "the option is a parameter whose default is `default'"
             (eq? (*magit-define-global-key-bindings*) 'default))

(magit-maybe-define-global-key-bindings #t)

(test-equal "C-x g is bound to the magit-status command symbol"
  'magit-status
  (lookup-key (current-global-map) (kbd "C-x g")))

(test-equal "C-x M-g is bound to magit-dispatch"
  'magit-dispatch
  (lookup-key (current-global-map) (kbd "C-x M-g")))

(test-equal "C-c M-g is bound to magit-file-dispatch"
  'magit-file-dispatch
  (lookup-key (current-global-map) (kbd "C-c M-g")))

(test-equal "the recommended set replaces them with C-c g and C-c f"
  '(magit-dispatch magit-file-dispatch)
  (parameterize ((*magit-define-global-key-bindings* 'recommended))
    (magit-maybe-define-global-key-bindings #t)
    (list (lookup-key (current-global-map) (kbd "C-c g"))
          (lookup-key (current-global-map) (kbd "C-c f")))))

(test-end "schemacs_external_magit_autoloads")
