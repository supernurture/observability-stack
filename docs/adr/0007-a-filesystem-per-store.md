# 0007: A fixed-size filesystem per data store

**Decision:** Loki, Tempo and Prometheus each store to a filesystem of their own, an ext4 image
loop-mounted from `/etc/fstab` (`scripts/data-volume.sh`), sized small and grown as needed.

**Why:** Loki and Tempo only delete by age, so a surge grows them without bound, and on a shared disk the
first to fill takes the others, Docker and the server down with it, alerts included. Measured on a full
volume (`tests/e2e/full-volume.sh`): Loki refuses pushes and recovers by itself once there is room;
Tempo keeps accepting, holds traces in memory and writes them when it can. Either way the damage stays
with that one store. Prometheus caps itself by size; its volume is the second line.

**Instead of:** a quota or LVM. Docker's local volumes cannot cap size on ext4; LVM would, where the server
has it, at the cost of a partitioning step this does not need. Tiered disk alerts give warning before
a volume is full; growing one is online.
