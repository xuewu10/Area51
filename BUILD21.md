# Build 21 · north-up map, glasses arrow, start flight

Version 1.5.3 (21), based on the verified multicolor Build 20. Phone UI remains unchanged.

- Map and track remain fixed north-up (north top, south bottom, west left, east right). Only the current-position arrow rotates clockwise with the glasses heading; numeric heading/status remain visible. Ground speed, GPS coordinates, track, and OSM data remain phone-sourced. No map downloads during flight.
- MWDATMotion uses actual glasses-source samples, device monotonic timestamps, gyro yaw integration, gravity compensation, and fresh magnetic corrections. Gyro-only relative heading is explicitly marked; GPS course or north is clearly labeled if no usable glasses data is delivered. No phone orientation data used. Motion is an experimental capability that must be enabled for the app in Wearables Developer Center; Mock data can verify the software path but physical sensor delivery requires ground testing.
- Instruments show exactly one genuine DAT button, Start Flight, only while not flying. The callback invokes the existing phone flight-start logic, with state check and debounce. After a successful start the button disappears. The in-flight selection toggles the instrument chart, not flight start. A native button uses a shorter image so it fits.
- Official Mock test exercises deterministic glasses Motion feed, unchanged GPS with a clockwise turn, and the native preflight screen. The map screenshots must show the world staying fixed and the current arrow changing. Native diagnostic renderings aren't official capture substitutes. The app is for ground testing until verified on the real device.

- Manual disconnect cancels rendering and observers first, stops Display before its parent session, and ignores expected errors from obsolete sends. The official Mock pipeline checks manual disconnect finishes without an error. Physical disconnect still needs ground verification.
