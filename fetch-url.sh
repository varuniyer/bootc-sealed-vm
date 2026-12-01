# Calls curl with the arguments given, and repeats a failed request up to three times.
# --retry-all-errors covers the statuses that --retry leaves out, like 618.
fetch_url() { curl -sSfL --retry 3 --retry-all-errors "$@"; }
