CREATE DATABASE IF NOT EXISTS oracle_msisdn;
CREATE USER 'oracle_msisdn'@'%' IDENTIFIED WITH mysql_native_password BY '602601b1097c8a521d1bc60f3ee93b99fced7f15';
GRANT ALL PRIVILEGES ON oracle_msisdn.* TO 'oracle_msisdn'@'%';
FLUSH PRIVILEGES;