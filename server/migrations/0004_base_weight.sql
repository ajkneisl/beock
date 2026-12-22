-- Lowest setting of a machine (lb); weights go base_weight, + increment, ... NULL means 0.
ALTER TABLE exercises ADD COLUMN base_weight REAL;
