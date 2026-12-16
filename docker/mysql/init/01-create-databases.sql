CREATE DATABASE IF NOT EXISTS colorist_production
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_as_ci;

CREATE DATABASE IF NOT EXISTS colorist_production_cache
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_as_ci;

CREATE DATABASE IF NOT EXISTS colorist_production_queue
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_as_ci;

CREATE DATABASE IF NOT EXISTS colorist_production_cable
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_0900_as_ci;

GRANT ALL PRIVILEGES ON
  colorist_production.* TO 'colorist'@'%';

GRANT ALL PRIVILEGES ON
  colorist_production_cache.* TO 'colorist'@'%';

GRANT ALL PRIVILEGES ON
  colorist_production_queue.* TO 'colorist'@'%';

GRANT ALL PRIVILEGES ON
  colorist_production_cable.* TO 'colorist'@'%';
