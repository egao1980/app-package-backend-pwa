(in-package #:app-package-backend-pwa)

;;; What keeps an application from being installed, or from starting offline.

(defun problem (kind subject control &rest arguments)
  (list (make-condition 'application-problem
                        :kind kind :subject subject
                        :message (apply #'format nil control arguments))))

(defun icon-problems (application)
  (let ((icon-set (application-icons application)))
    (cond ((null icon-set)
           (problem :missing-icons application
                    "a browser installs no application without icons"))
          ((> 512 (or (ignore-errors (icon-set-largest-size icon-set)) 512))
           (problem :small-icon icon-set
                    "its largest source has ~D pixels a side, the manifest needs 512"
                    (icon-set-largest-size icon-set))))))

(defun function-problems (application bundle backend)
  (let ((kept (getf bundle :keep-functions))
        (entry (entry-function bundle backend)))
    (flet ((not-kept (function)
             (when (and function (not (member function kept :test #'string-equal)))
               (problem :function-not-kept application
                        "the worker calls ~A, which is not in :keep-functions of the ~
                         world's system"
                        function))))
      (append (unless entry
                (problem :missing-entry-function application
                         "none of the functions that the world keeps is called ENTRY, and ~
                          the backend has no :entry-function"))
              (not-kept entry)
              (not-kept (start-function bundle backend))
              (not-kept (save-function bundle backend))))))

(defun worker-problems (application bundle backend paths)
  (flet ((missing (path control &rest arguments)
           (unless (member path paths :test #'string=)
             (apply #'problem :missing-file path control arguments))))
    (append
     (missing "js/modules.js"
              "the bundle has no js/modules.js, the JavaScript of its Lisp systems; the ~
               file named by :after-load in the .asd writes it")
     (when (pwa-backend-threads backend)
       (loop for path in '("miser-worker-threads.js" "miser-worker-threads.wasm")
             append (missing path "no payload holds ~A, the virtual machine with threads"
                             path)))
     (loop for path in (pwa-backend-worker-scripts backend)
           append (missing path "no payload holds the worker's script ~A" path))
     (function-problems application bundle backend))))

;;; The page

(defun page-references (page)
  "The addresses of the files that PAGE, a parsed document, loads."
  (loop for (tag attribute) in '(("script" "src") ("link" "href") ("img" "src")
                                 ("source" "src") ("audio" "src") ("video" "src"))
        append (loop for element in (html-protocol:select page tag)
                     for address = (html-protocol:element-attr element attribute)
                     when (and address (plusp (length address)))
                       collect address)))

(defun local-path (address)
  "The path in the package that ADDRESS, from the page, names; NIL for another site."
  (let* ((end (or (position-if (lambda (char) (find char "?#")) address)
                  (length address)))
         (path (subseq address 0 end))
         (colon (position #\: path)))
    (cond ((starts-with "//" path) nil)
          ((and colon (not (find #\/ path :end colon))) nil)
          ((starts-with "./" path) (subseq path 2))
          (t path))))

(defun page-problems (html paths)
  "What is wrong with HTML, the text of index.html, in a package with the files PATHS."
  (let* ((references (remove nil (mapcar #'local-path
                                         (page-references (html-protocol:parse html))))))
    (append
     (loop for (path effect) in '(("manifest.webmanifest" "cannot be installed")
                                  ("pwa.js" "does not start the worker"))
           unless (member path references :test #'string=)
             append (problem :page-without-file path
                             "index.html does not load ~A, so the application ~A"
                             path effect))
     (loop for path in (remove-duplicates references :test #'string= :from-end t)
           unless (and (plusp (length path))
                       (kept-path-p path)
                       (member path paths :test #'string=))
             append (problem :page-file path
                             "index.html loads ~A, which the service worker ~
                              ~:[does not keep~;cannot keep: no payload holds it~]"
                             path (not (member path paths :test #'string=)))))))

(defun start-url-problems (backend paths)
  (let* ((url (pwa-backend-start-url backend))
         (path (and (starts-with "./" url) (local-path url))))
    (unless (and path (or (string= "" path) (member path paths :test #'string=)))
      (problem :bad-start-url url
               "the start URL ~S is not ./ or a file of the application, such as ~
                ./?from=icon or ./start.html"
               url))))

(defparameter *written-paths*
  (append (mapcar #'first *icons*)
          '("favicon.ico" "worker.js" "index.html" "manifest.webmanifest" "pwa.js" "sw.js"))
  "The files that the backend writes, or the application has in their place.")

;; Only BACKEND is specialised, so the protocol's own problems come first.
(defmethod application-problems append (application (backend pwa-backend))
  (let* ((entries (handler-bind (((or missing-payload-source duplicate-tree-path)
                                   ;; The protocol reports both.
                                   #'continue))
                    (payload-entries application backend)))
         (paths (append (mapcar #'tree-entry-path entries) *written-paths*))
         (bundle (world-bundle application backend))
         (entry-point (application-primary-entry-point application)))
    (flet ((entry (path)
             (find path entries :key #'tree-entry-path :test #'string=)))
      (append
       (icon-problems application)
       (cond (bundle
              (unless (entry "worker.js")
                (worker-problems application bundle backend paths)))
             ((and entry-point (entry-point-path entry-point application backend))
              (problem :not-a-world entry-point
                       "~A is not the world of a bundle for the browser: build it with ~
                        cl-repo bundle --target emscripten/wasm32"
                       (entry-point-executable entry-point))))
       (loop for path in '("manifest.webmanifest" "pwa.js" "sw.js")
             when (entry path)
               append (problem :reserved-path path "~A is a file that the backend writes"
                               path))
       (start-url-problems backend paths)
       (page-problems (if (entry "index.html")
                          (encoding-protocol:decode (tree-entry-octets (entry "index.html")))
                          (index-page application backend))
                      paths)))))
