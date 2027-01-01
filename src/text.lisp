(in-package #:app-package-backend-pwa)

;;; The text files that the backend writes. Each is a function of the description, so it
;;; can be looked at without staging anything.

;;; Files of the package

(defun starts-with (prefix string)
  (and (<= (length prefix) (length string))
       (string= prefix string :end2 (length prefix))))

(defun ends-with (suffix string)
  (and (<= (length suffix) (length string))
       (string= suffix string :start2 (- (length string) (length suffix)))))

(defun hidden-path-p (path)
  "True when a segment of PATH starts with . or _. A static host keeps such a file to
itself (.htaccess, _headers) or does not serve it."
  (or (find (char path 0) "._")
      (loop for slash = (position #\/ path) then (position #\/ path :start (1+ slash))
            while slash
              thereis (and (< (1+ slash) (length path))
                           (find (char path (1+ slash)) "._")))))

(defun kept-path-p (path)
  "True when the service worker keeps the file PATH. What is in data/ the application asks
the network for, and the documents are not part of it."
  (not (or (string= "sw.js" path)
           (hidden-path-p path)
           (some (lambda (directory) (starts-with directory path))
                 '("data/" "doc/" "licenses/")))))

(defun kept-paths (tree)
  "The paths of the files in TREE that the service worker keeps, sorted."
  (sort (loop for entry in (tree-entries tree)
              for path = (tree-entry-path entry)
              when (and (eq :file (tree-entry-type entry)) (kept-path-p path))
                collect path)
        #'string<))

;;; The world

(defun world-bundle (application backend)
  "The manifest of the bundle that holds the world of APPLICATION's primary entry point,
or NIL when the entry point runs something else."
  (let* ((entry-point (application-primary-entry-point application))
         (bundle (and entry-point (entry-point-bundle entry-point application backend))))
    (and bundle (getf bundle :world) bundle)))

(defun world-path (application backend)
  "The path of the world in the package."
  (format nil "~A~:[~;.gz~]"
          (entry-point-path (application-primary-entry-point application)
                            application backend)
          (pwa-backend-pack-world backend)))

(defun kept-function (name given bundle)
  "GIVEN, or the function called NAME among those that BUNDLE's world keeps."
  (or given
      (find name (getf bundle :keep-functions)
            :key (lambda (function) (subseq function (1+ (or (position #\: function :from-end t) -1))))
            :test #'string-equal)))

(defun entry-function (bundle backend)
  (kept-function "entry" (pwa-backend-entry-function backend) bundle))

(defun start-function (bundle backend)
  (kept-function "start" (pwa-backend-start-function backend) bundle))

(defun save-function (bundle backend)
  (kept-function "save" (pwa-backend-save-function backend) bundle))

;;; JavaScript. The files are fixed; what differs is one constant in front of them.

(defun web-file (name)
  (uiop:read-file-string (asdf:system-relative-pathname "app-package-backend-pwa"
                                                        (concatenate 'string "web/" name))))

(defparameter *worker-script* (web-file "worker.js"))
(defparameter *page-script* (web-file "pwa.js"))
(defparameter *service-worker* (web-file "sw.js"))

(defun with-constant (name value script)
  "SCRIPT after the definition of the constant NAME, VALUE as JSON."
  (format nil "const ~A = ~A;~2%~A" name (json-protocol:encode value) script))

(defun json-array (list)
  (coerce list 'vector))

(defun configuration-paths (application backend)
  "The paths of APPLICATION's configuration files, sorted."
  (let ((directory (role-directory backend application :configuration)))
    (remove-if-not (lambda (path) (starts-with directory path))
                   (mapcar #'tree-entry-path (payload-entries application backend)))))

(defun virtual-machine-script (bundle backend)
  "The script that defines createMiser."
  (if (pwa-backend-threads backend)
      "miser-worker-threads.js"
      (find-if (lambda (path) (ends-with ".js" path)) (getf bundle :vm))))

(defun worker-script (application backend &optional build)
  "The text of worker.js: it loads the virtual machine, the JavaScript of the Lisp systems
and the application's own, then the world, and passes messages. BUILD, a string, names the
build: only the same one starts a world that was saved in the browser."
  (let ((bundle (world-bundle application backend)))
    (with-constant "APP"
      `(("scripts" . ,(json-array (list* (virtual-machine-script bundle backend)
                                         "js/modules.js"
                                         (pwa-backend-worker-scripts backend))))
        ("world" . ,(world-path application backend))
        ("configuration" . ,(json-array (configuration-paths application backend)))
        ("start" . ,(or (start-function bundle backend) :null))
        ("entry" . ,(or (entry-function bundle backend) :null))
        ("save" . ,(or (save-function bundle backend) :null))
        ("build" . ,(or build :null))
        ("threads" . ,(or (pwa-backend-threads backend) :null)))
      *worker-script*)))

(defun page-script (application backend)
  "The text of pwa.js, the page's side of the worker and of the service worker."
  (with-constant "PWA"
    `(("updateNotice" . ,(or (pwa-backend-update-notice backend) :null))
      ("threads" . ,(if (pwa-backend-threads backend) t nil))
      ("saves" . ,(if (save-function (world-bundle application backend) backend) t nil)))
    *page-script*))

(defun files-digest (tree paths)
  "The SHA-256 of the names and contents of the files PATHS of TREE, in hex."
  (flet ((digest (octets)
           (encoding-protocol:encode-base16 (crypto-protocol:digest octets) :case :lower)))
    (digest (encoding-protocol:encode
             (format nil "~{~A ~A~%~}"
                     (loop for path in paths
                           collect (digest (tree-entry-octets (tree-entry tree path)))
                           collect path))))))

(defun build-digest (tree)
  "What names the content of the files of TREE that are kept."
  (subseq (files-digest tree (kept-paths tree)) 0 16))

(defun service-worker (application tree)
  "The text of sw.js for the files of TREE, an install tree. Its cache is named after
their digest: another content is another service worker."
  (with-constant "BUILD"
    `(("name" . ,(application-name application))
      ("digest" . ,(build-digest tree))
      ("files" . ,(json-array (kept-paths tree))))
    *service-worker*))

;;; The manifest

(defparameter *icons*
  '(("icons/icon-192.png" 192 "any")
    ("icons/icon-512.png" 512 "any")
    ("icons/maskable-512.png" 512 "maskable"))
  "The manifest's icons: path, side and purpose.")

(defun file-handler (media-type backend)
  (let ((extensions (media-type-extensions media-type backend)))
    (when extensions
      `(("action" . "./")
        ("accept" . ((,media-type . ,(json-array extensions))))))))

(defun web-manifest (application backend)
  "The text of manifest.webmanifest. It has no id: a browser resolves one against the
origin, so that two applications on a host could not be told apart. Without it the
identity is the start URL."
  (let ((schemes (remove-if-not #'scheme-allowed-p
                                (desktop-entry-list application #'desktop-entry-url-schemes)))
        (categories (desktop-entry-list application #'desktop-entry-categories))
        (handlers (loop for type in (desktop-entry-list application
                                                        #'desktop-entry-mime-types)
                        for handler = (file-handler type backend)
                        when handler collect handler))
        (description (or (application-summary application)
                         (application-description application)))
        (name (application-display-name application)))
    (json-protocol:encode
     `(("name" . ,name)
       ("short_name" . ,(or (pwa-backend-short-name backend) name))
       ,@(when description `(("description" . ,description)))
       ("lang" . ,(pwa-backend-language backend))
       ("start_url" . ,(pwa-backend-start-url backend))
       ("scope" . "./")
       ("display" . ,(string-downcase (pwa-backend-display backend)))
       ("theme_color" . ,(pwa-backend-theme-color backend))
       ("background_color" . ,(pwa-backend-background-color backend))
       ("icons" . ,(json-array
                    (loop for (path side purpose) in *icons*
                          collect `(("src" . ,path)
                                    ("sizes" . ,(format nil "~Dx~:*~D" side))
                                    ("type" . "image/png")
                                    ("purpose" . ,purpose)))))
       ,@(when categories
           `(("categories" . ,(json-array (mapcar #'string-downcase categories)))))
       ,@(when handlers
           `(("file_handlers" . ,(json-array handlers))))
       ,@(when schemes
           `(("protocol_handlers"
              . ,(json-array (loop for scheme in schemes
                                   collect `(("protocol" . ,scheme)
                                             ("url" . "./?url=%s"))))))))
     :style :python :ensure-ascii nil :indent 2)))

;;; The page

(defun index-page (application backend)
  "The text of index.html: an element with the id app, pwa.js, and the backend's styles and
scripts. An application that stages its own index.html does not get this one."
  (labels ((element (name attributes &rest children)
             (html-protocol:make-html-element
              name :attributes (loop for (attribute value) on attributes by #'cddr
                                     collect (cons attribute value))
                   :children children))
           (text (string)
             (make-instance 'html-protocol:html-text :data string)))
    (let* ((description (application-summary application))
           (page (element "html" (list "lang" (pwa-backend-language backend))
                   (apply #'element "head" '()
                     `(,(element "meta" '("charset" "utf-8"))
                       ,(element "meta" '("name" "viewport"
                                          "content" "width=device-width, initial-scale=1"))
                       ,(element "title" '() (text (application-display-name application)))
                       ,@(when description
                           (list (element "meta" (list "name" "description"
                                                       "content" description))))
                       ,(element "meta" (list "name" "theme-color"
                                              "content" (pwa-backend-theme-color backend)))
                       ,(element "link" '("rel" "manifest" "href" "manifest.webmanifest"))
                       ,(element "link" '("rel" "icon" "href" "favicon.ico" "sizes" "32x32"))
                       ,(element "link" '("rel" "apple-touch-icon" "href" "icons/icon-192.png"))
                       ,@(loop for style in (pwa-backend-styles backend)
                               collect (element "link" (list "rel" "stylesheet"
                                                             "href" style)))))
                   (apply #'element "body" '()
                          (element "div" '("id" "app"))
                          (loop for script in (list* "pwa.js" (pwa-backend-scripts backend))
                                collect (element "script" (list "src" script)))))))
      (format nil "<!DOCTYPE html>~%~A~%" (html-protocol:serialize (html-protocol:make-html-document :children (list page)))))))
