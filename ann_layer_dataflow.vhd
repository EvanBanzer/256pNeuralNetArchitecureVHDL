-- Should be the same entity as the behavioral/Gold model
-- Splits up into a state machine and datapath, where each clk does, at most, 1 multiply, add, or ReLU per neuron
-- N_OUT neurons should work in parallel 

-- IDLE: Waiting start while the mode picks load or inference
-- LOAD_W: Storing weights/bias from din
-- READ_IMG: Storing N_IN pixels from din 
-- BIAS: Uses acc(j) <= 256 * bias(j)
-- MULt: prod(j) <= pixel(i) * weight(j, i)
-- ADD: acc(j) <= acc(j) + prod(j) as we go to the next pixel
-- ACTIVATE: ReLU + saturate / result(j) <= acc/32
-- SEND_OUT: There should only be 1 result per clock on dout

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

architecture dataflow of ann_layer is
  type state_type is (IDLE, LOAD_W, READ_IMG, BIAS, MULT, ADD, ACTIVATE, SEND_OUT);
  type weight_array is array (0 to N_OUT-1, 0 to N_IN) of integer; -- So basically column N_IN = bias
  type pixel_array is array (0 to N_IN-1) of integer;
  type neuron_array is array (0 to N_OUT-1) of integer;

  signal State, Nextstate : state_type;

-- control signals from controller to datapath
signal clr_cnt, inc_cnt : std_logic;
signal ld_w, ld_px : std_logic;
signal ld_bias, do_mul, do_add : std_logic;
signal act, send : std_logic;

signal last_w, last_px, last_out : std_logic;

-- Datapath registers
signal weights : weight_array;
signal pixels : pixel_array;
signal prod : neuron_array;
signal acc : neuron_array;
signal result : neuron_array;
signal cnt : integer := 0; -- word/pixel/output counter

begin

process(State, start, mode, in_valid, last_w, last_px, last_out)
begin 
  clr_cnt <= '0'; inc_cnt <= '0'; ld_w <='0'; ld_px <='0';
  ld_bias <= '0'; do_mul <= '0'; do_add<='0'; act<= '0'; send <='0';
