# Make observation schedules explicit

State-space callers previously inferred static versus time-varying observation schedules from tensor shape, with different modules assigning different meanings to the same rank. We will expose an opaque `BstsNx.ObservationSchedule` value that requires new callers to declare the schedule kind, while preserving existing `ModelSpec.h` and Kalman-filter forms as compatibility adapters. This prevents coincidental dimensions from changing meaning without imposing a breaking migration on current library users.
