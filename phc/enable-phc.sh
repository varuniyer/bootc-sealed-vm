#!/usr/bin/env bash
set -euo pipefail

# The ENA driver turns its PTP hardware clock (PHC) on only as it reloads.
address=$(basename /sys/bus/pci/drivers/ena/*:*:*)
devlink dev param set "pci/$address" name enable_phc value true cmode driverinit
devlink dev reload "pci/$address"
