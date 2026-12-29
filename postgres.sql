\getenv platform_password PLATFORM_DB_PASSWORD
\getenv portal_password PORTAL_DB_PASSWORD
\getenv controller_password CONTROLLER_DB_PASSWORD
CREATE ROLE platform LOGIN PASSWORD :'platform_password';
CREATE ROLE portal LOGIN PASSWORD :'portal_password';
CREATE ROLE controller LOGIN PASSWORD :'controller_password';
CREATE DATABASE platform OWNER platform;
CREATE DATABASE portal OWNER portal;
CREATE DATABASE controller OWNER controller;
REVOKE CONNECT ON DATABASE platform, portal, controller FROM PUBLIC;
