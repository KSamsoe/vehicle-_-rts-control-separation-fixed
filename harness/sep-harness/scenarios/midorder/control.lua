-- The circle case, run on a headless server, which saves itself as saves/midorder.zip while
-- every tank is in the middle of its order. See harness/midorder.py.
--
-- (The --test-scenario mode ignores requests to save, and a server takes no --test-arg, hence
-- a scenario of its own that sets the argument and hands over to the main script.)
HARNESS_ARG = "circle:save"
require("__sep-harness__/scenarios/sep/control")
