-------------------------------------------------------------------------------
-- ECE 341 Fall 2026 - one-layer ANN project
-- tb_ann_layer_compare.vhd : runs the behavioral (Gold) model and the
-- dataflow model at the same time on the same inputs. Every output of
-- both models is checked against targets.txt and against each other.
--
-- Set DIR, N_IN, N_OUT and N_IMG for the data set:
--   set1_4in_1neuron       N_IN = 4,   N_OUT = 1,  N_IMG = 5
--   set2_8x8_1neuron       N_IN = 64,  N_OUT = 1,  N_IMG = 10
--   set3_8x8_10neurons     N_IN = 64,  N_OUT = 10, N_IMG = 13
--   set4_16x16_10neurons   N_IN = 256, N_OUT = 10, N_IMG = 19 (default)
--
-- Scenarios run for each data set:
--   1. Reset, load weights, run every image back to back
--   2. Same images again with in_valid gaps while pixels are sent
--   3. Reset in the middle of an image, reload weights, run image 0 again
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity tb_ann_layer_compare is
  generic (
	DIR : string := "C:/My_Designs/ANN16by16_r0/ANN16by16/data/set4_16x16_10neurons/";
    N_IN : positive := 256;
    N_OUT : positive := 10;
    N_IMG : positive := 19
  );
end entity;

architecture test of tb_ann_layer_compare is
  component ann_layer is
    generic (
      N_IN : positive := 256;
      N_OUT : positive := 10
    );
    port (
      clk, rst, start, mode, in_valid : in std_logic;
      din : in std_logic_vector(15 downto 0);
      out_valid : out std_logic;
      out_idx : out std_logic_vector(3 downto 0);
      dout : out std_logic_vector(15 downto 0);
      done : out std_logic
    );
  end component;

  constant CLK_PERIOD : time := 10 ns; -- 100 MHz
  constant MAX_CYCLES : positive := 2 * N_IN * N_OUT + N_OUT + 10;
  type output_vector is array (0 to N_OUT-1) of integer;

  -- Inputs shared by both models
  signal clk : std_logic := '0';
  signal rst, start, mode, in_valid : std_logic := '0';
  signal din : std_logic_vector(15 downto 0) := (others => '0');
  -- Outputs of each model
  signal beh_valid, beh_done, df_valid, df_done : std_logic;
  signal beh_idx, df_idx : std_logic_vector(3 downto 0);
  signal beh_dout, df_dout : std_logic_vector(15 downto 0);

  function blank(row : string) return boolean is
  begin
    for i in row'range loop
      if row(i) /= ' ' and row(i) /= character'val(9)
        and row(i) /= character'val(13) then
        return false;
      end if;
    end loop;
    return true;
  end function;

  procedure read_data_line(file f : text; variable row : inout line) is
  begin
    loop
      assert not endfile(f) report "The data file ended too soon" severity failure;
      readline(f, row);
      exit when not blank(row.all);
    end loop;
  end procedure;

begin
  clk <= not clk after CLK_PERIOD / 2;

  -- Gold model
  beh : ann_layer
    generic map (N_IN => N_IN, N_OUT => N_OUT)
    port map (
      clk => clk, rst => rst, start => start, mode => mode,
      in_valid => in_valid, din => din,
      out_valid => beh_valid, out_idx => beh_idx, dout => beh_dout, done => beh_done
    );

  -- Model under test
  df : ann_layer
    generic map (N_IN => N_IN, N_OUT => N_OUT)
    port map (
      clk => clk, rst => rst, start => start, mode => mode,
      in_valid => in_valid, din => din,
      out_valid => df_valid, out_idx => df_idx, dout => df_dout, done => df_done
    );

  process
    variable checked : natural := 0;

    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns; -- Let both models' clocked outputs settle
    end procedure;

    procedure reset_both is
    begin
      rst <= '1';
      tick;
      rst <= '0';
      assert beh_valid = '0' and beh_done = '0' and df_valid = '0' and df_done = '0'
        report "Reset did not clear the outputs" severity failure;
    end procedure;

    procedure begin_job(job : std_logic) is
    begin
      mode <= job;
      start <= '1';
      tick;
      start <= '0';
    end procedure;

    -- Load weights.txt into both models. Every 7th word has an idle clock first.
    procedure load_weights is
      file f_w : text;
      variable l_w : line;
      variable value : integer;
      variable count : natural := 0;
    begin
      file_open(f_w, DIR & "weights.txt", read_mode);
      begin_job('0');
      for j in 0 to N_OUT-1 loop
        read_data_line(f_w, l_w);
        for i in 0 to N_IN loop
          read(l_w, value);
          if count mod 7 = 6 then
            in_valid <= '0';
            tick;
          end if;
          din <= std_logic_vector(to_signed(value, 16));
          in_valid <= '1';
          tick;
          count := count + 1;
        end loop;
      end loop;
      in_valid <= '0';
      file_close(f_w);
      assert beh_done = '1' and df_done = '1'
        report "Weight loading did not finish in both models" severity failure;
    end procedure;

    -- Send one image, then collect and compare all N_OUT outputs.
    -- With gaps = true, every 5th pixel has an idle clock first.
    procedure run_image(k : natural; variable l_in, l_tgt : inout line;
                        gaps : boolean) is
      variable value, cycles : integer;
      variable target, beh_out, df_out : output_vector;
      variable beh_count, df_count : natural := 0;
    begin
      for j in 0 to N_OUT-1 loop
        read(l_tgt, target(j));
      end loop;

      begin_job('1');
      for i in 0 to N_IN-1 loop
        read(l_in, value);
        if gaps and i mod 5 = 4 then
          in_valid <= '0';
          tick;
        end if;
        din <= x"00" & std_logic_vector(to_unsigned(value, 8));
        in_valid <= '1';
        tick;
      end loop;
      in_valid <= '0';

      -- The models finish at different times, so record each one's outputs
      cycles := 0;
      while beh_count < N_OUT or df_count < N_OUT loop
        if beh_valid = '1' then
          assert to_integer(unsigned(beh_idx)) = beh_count
            report "Behavioral outputs out of order" severity failure;
          beh_out(beh_count) := to_integer(signed(beh_dout));
          beh_count := beh_count + 1;
        end if;
        if df_valid = '1' then
          assert to_integer(unsigned(df_idx)) = df_count
            report "Dataflow outputs out of order" severity failure;
          df_out(df_count) := to_integer(signed(df_dout));
          df_count := df_count + 1;
        end if;
        exit when beh_count = N_OUT and df_count = N_OUT;
        tick;
        cycles := cycles + 1;
        assert cycles <= MAX_CYCLES report "Timed out waiting for outputs" severity failure;
      end loop;

      for j in 0 to N_OUT-1 loop
        assert beh_out(j) = df_out(j)
          report "Models disagree: image " & integer'image(k) &
            ", neuron " & integer'image(j) &
            ", behavioral " & integer'image(beh_out(j)) &
            ", dataflow " & integer'image(df_out(j)) severity failure;
        assert df_out(j) = target(j)
          report "Wrong result: image " & integer'image(k) &
            ", neuron " & integer'image(j) &
            ", expected " & integer'image(target(j)) &
            ", got " & integer'image(df_out(j)) severity failure;
        checked := checked + 1;
      end loop;
    end procedure;

    -- Run every image in inputs.txt
    procedure run_all(gaps : boolean) is
      file f_in, f_tgt : text;
      variable l_in, l_tgt : line;
    begin
      file_open(f_in, DIR & "inputs.txt", read_mode);
      file_open(f_tgt, DIR & "targets.txt", read_mode);
      for k in 0 to N_IMG-1 loop
        read_data_line(f_in, l_in);
        read_data_line(f_tgt, l_tgt);
        run_image(k, l_in, l_tgt, gaps);
        tick;
      end loop;
      file_close(f_in);
      file_close(f_tgt);
    end procedure;

    -- Start image 0, reset halfway through its pixels, then run it properly
    procedure reset_mid_image is
      file f_in, f_tgt : text;
      variable l_in, l_tgt : line;
    begin
      begin_job('1');
      for i in 0 to N_IN/2 loop
        din <= x"0001";
        in_valid <= '1';
        tick;
      end loop;
      in_valid <= '0';
      reset_both;
      tick;
      assert beh_valid = '0' and df_valid = '0'
        report "Output appeared after reset" severity failure;
      load_weights;
      file_open(f_in, DIR & "inputs.txt", read_mode);
      file_open(f_tgt, DIR & "targets.txt", read_mode);
      read_data_line(f_in, l_in);
      read_data_line(f_tgt, l_tgt);
      run_image(0, l_in, l_tgt, false);
      file_close(f_in);
      file_close(f_tgt);
    end procedure;

  begin
    reset_both;
    load_weights;

    report "Scenario 1: all images back to back" severity note;
    run_all(false);

    report "Scenario 2: all images with in_valid gaps" severity note;
    run_all(true);

    report "Scenario 3: reset in the middle of an image" severity note;
    reset_mid_image;

    report "PASS: " & integer'image(checked) &
      " outputs matched in both models and targets.txt" severity note;
    stop;
    wait;
  end process;
end architecture;

-- Behavioral model as the Gold model, dataflow model under test
configuration tb_ann_layer_compare_cfg of tb_ann_layer_compare is
  for test
    for beh : ann_layer
      use entity work.ann_layer(behavioral);
    end for;
    for df : ann_layer
      use entity work.ann_layer(dataflow);
    end for;
  end for;
end configuration tb_ann_layer_compare_cfg;
