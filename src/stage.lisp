(in-package #:app-package-backend-pwa)

(defun payload-entries (application backend)
  "The entries of the files in APPLICATION's payloads that the web application needs. The
bundle's manifest is not one, nor the layout file for programs that run from a directory,
nor with threads the virtual machine that has none."
  (let ((unused (list* "bundle.sexp" "app-package.sexp"
                       (when (pwa-backend-threads backend)
                         (getf (world-bundle application backend) :vm)))))
    (remove-if (lambda (entry)
                 (or (eq :directory (tree-entry-type entry))
                     (member (tree-entry-path entry) unused :test #'string=)))
               (tree-entries (stage-payloads application backend)))))

(defun gzip (octets)
  (compression-protocol:compress octets :algorithm :gzip))

;;; Icons

(defun color-octets (color)
  "The red, green and blue of COLOR, a string #rrggbb."
  (loop for start in '(1 3 5)
        collect (parse-integer color :start start :end (+ start 2) :radix 16)))

(defun maskable-icon (icon-set size color)
  "The icon on a ground of COLOR, as large as a round mask leaves visible: the circle in
which nothing is cut off has 4/5 of the SIZE as its diameter."
  (let* ((pixels (make-array (* 4 size size) :element-type '(unsigned-byte 8)
                                             :initial-element 255))
         (ground (image-protocol:make-image :width size :height size :format :rgba
                                            :pixels pixels))
         (side (* 2 (round (* size 4/5) 2)))
         (offset (/ (- size side) 2)))
    (loop with (red green blue) = (color-octets color)
          for index from 0 below (length pixels) by 4
          do (setf (aref pixels index) red
                   (aref pixels (+ index 1)) green
                   (aref pixels (+ index 2)) blue))
    (image-protocol:composite-image ground (icon-image icon-set side)
                                    :x offset :y offset)))

(defun icon-octets (icon-set size purpose backend)
  (if (string= "maskable" purpose)
      (image-protocol:encode-image
       (maskable-icon icon-set size (pwa-backend-background-color backend)) :png)
      (icon-png icon-set size)))

(defun favicon (icon-set)
  (image-protocol:encode-image
   (image-protocol:icon-images (icon-image icon-set 48) :ico :sizes '(16 32 48)) :ico))

;;; Staging

(defun compressible-p (path)
  "True when a compressed copy of PATH is smaller. Images and packed files are not."
  (notany (lambda (suffix) (ends-with suffix path))
          '(".png" ".jpg" ".jpeg" ".gif" ".webp" ".avif" ".ico" ".woff" ".woff2"
            ".gz" ".br" ".zip" ".mp3" ".mp4" ".ogg" ".webm")))

(defun add-compressed-copies (tree algorithms)
  (loop for entry in (tree-entries tree)
        for path = (tree-entry-path entry)
        when (and (eq :file (tree-entry-type entry))
                  (compressible-p path)
                  (not (hidden-path-p path)))
          do (dolist (algorithm algorithms)
               (tree-add-file tree
                              (format nil "~A.~A" path
                                      (ecase algorithm (:gzip "gz") (:br "br")))
                              (compression-protocol:compress
                               (tree-entry-octets entry) :algorithm algorithm)))))

(defmethod stage-application (application (backend pwa-backend))
  (let ((world (entry-point-path (application-primary-entry-point application)
                                 application backend))
        (icon-set (application-icons application))
        (tree (make-install-tree)))
    (dolist (entry (payload-entries application backend))
      (let ((path (tree-entry-path entry))
            (octets (tree-entry-octets entry)))
        (if (and (pwa-backend-pack-world backend) (string= path world))
            (tree-add-file tree (world-path application backend) (gzip octets))
            (tree-add-file tree path octets))))
    ;; The application's own page, worker and icons are used in place of these.
    (flet ((add-missing (path make)
             (unless (tree-entry tree path)
               (tree-add-file tree path (funcall make)))))
      (loop for (path size purpose) in *icons*
            do (let ((size size) (purpose purpose))
                 (add-missing path (lambda ()
                                     (icon-octets icon-set size purpose backend)))))
      (add-missing "favicon.ico" (lambda () (favicon icon-set)))
      (add-missing "index.html" (lambda () (index-page application backend)))
      (tree-add-file tree "manifest.webmanifest" (web-manifest application backend))
      (tree-add-file tree "pwa.js" (page-script application backend))
      ;; The digest of all that is there by now names the build for a saved world.
      (add-missing "worker.js"
                   (lambda ()
                     (worker-script application backend (build-digest tree)))))
    (tree-add-file tree "sw.js" (service-worker application tree))
    (add-compressed-copies tree (pwa-backend-precompressed backend))
    tree))
