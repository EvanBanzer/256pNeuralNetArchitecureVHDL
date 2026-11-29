library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity tb_ann_layer_behavioral is
  generic (
    DIR : string := "C:/My_Designs/ANN16by16/data/set4_16x16_10neurons/";
    N_IMG : positive := 19
  );
end entity;

architecture test of tb_ann_layer_behavioral is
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

  constant N_IN : positive := 256; -- One 16 by 16 image.
  constant N_OUT : positive := 10;
  constant CLK_PERIOD : time := 10 ns; -- 100 MHz, within the 10 to 200 MHz range.
  constant MAX_CYCLES : positive := 2 * N_IN * N_OUT + N_OUT + 10;
  signal clk : std_logic := '0';
  signal rst, start, mode, in_valid : std_logic := '0';
  signal din : std_logic_vector(15 downto 0) := (others => '0');
  signal dout : std_logic_vector(15 downto 0);
  signal out_valid, done : std_logic;
  signal out_idx : std_logic_vector(3 downto 0);
  type pixel_vector is array (0 to N_IN-1) of unsigned(7 downto 0);
  type output_vector is array (0 to N_OUT-1) of integer;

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
  dut : ann_layer
    generic map (N_IN => N_IN, N_OUT => N_OUT)
    port map (
      clk => clk, rst => rst, start => start, mode => mode,
      in_valid => in_valid, din => din,
      out_valid => out_valid, out_idx => out_idx, dout => dout, done => done
    );

  process
    file f_w, f_in, f_tgt : text;
    variable l_w, l_in, l_tgt : line;
    variable value : integer;
    variable pixels : pixel_vector;
    variable target : output_vector;
    variable received, cycles : natural := 0;

    procedure tick is
    begin
      wait until rising_edge(clk);
      wait for 1 ns; -- Let the layer's clocked outputs settle before reading them.
    end procedure;

    procedure begin_job(job : std_logic) is
    begin
      mode <= job;
      start <= '1';
      tick;
      start <= '0';
      assert done = '0' and out_valid = '0'
        report "Start did not clear the previous job" severity failure;
    end procedure;	   
  begin		   
	--Enters IDLE phase and clears outputs.
    rst <= '1';
    tick;
    rst <= '0';
    assert out_valid = '0' and done = '0' and dout = x"0000" and out_idx = "0000"
      report "Reset did not clear the outputs" severity failure;

    -- Load fixed weights and biases from the file; this is not training.
    file_open(f_w, DIR & "weights.txt", read_mode);
    begin_job('0');
    for j in 0 to N_OUT-1 loop
      read_data_line(f_w, l_w);
      for i in 0 to N_IN loop
        read(l_w, value);
        assert value >= -32768 and value <= 32767
          report "Weight or bias is outside signed 16-bit range" severity failure;
        din <= std_logic_vector(to_signed(value, 16));
        in_valid <= '1';
        tick;
        assert out_valid = '0' report "Output appeared during loading" severity failure;
        if j = N_OUT-1 and i = N_IN then
          assert done = '1' report "Weight loading did not finish" severity failure;
        else
          assert done = '0' report "Weight loading finished too early" severity failure;
        end if;
      end loop;
    end loop;
    in_valid <= '0';
    file_close(f_w);

    --Read one image and its expected outputs, then run the first layer.
    file_open(f_in, DIR & "inputs.txt", read_mode);
    file_open(f_tgt, DIR & "targets.txt", read_mode);
    for k in 0 to N_IMG-1 loop
      read_data_line(f_in, l_in);
      for i in 0 to N_IN-1 loop
        read(l_in, value);
        assert value >= 0 and value <= 255
          report "A pixel must be between 0 and 255" severity failure;
        pixels(i) := to_unsigned(value, 8);
      end loop;

 
      read_data_line(f_tgt, l_tgt);
      for j in 0 to N_OUT-1 loop
        read(l_tgt, target(j));
        assert target(j) >= 0 and target(j) <= 32767
          report "Target is outside the ReLU output range" severity failure;
      end loop;

      begin_job('1');
      for i in 0 to N_IN-1 loop
        din <= x"00" & std_logic_vector(pixels(i));
        in_valid <= '1';
        tick;
        assert out_valid = '0' and done = '0'
          report "Layer finished before receiving the whole image" severity failure;
      end loop;
      in_valid <= '0';

      received := 0;
      cycles := 0;
      while received < N_OUT loop
        tick;
        cycles := cycles + 1;
        assert cycles <= MAX_CYCLES report "Timed out waiting for outputs" severity failure;
        if out_valid = '1' then
          assert to_integer(unsigned(out_idx)) = received
            report "Outputs arrived in the wrong neuron order" severity failure;
          value := to_integer(signed(dout));
          assert value = target(received)
            report "Wrong result: image " & integer'image(k) &
              ", neuron " & integer'image(received) &
              ", expected " & integer'image(target(received)) &
              ", got " & integer'image(value) severity failure;
          received := received + 1;
        end if;
        if received = N_OUT then
          assert done = '1' report "Final output did not set done" severity failure;
        else
          assert done = '0' report "Done arrived before all outputs" severity failure;
        end if;
      end loop;

      tick;
      assert out_valid = '0' and done = '1'
        report "Done must stay high after the last output" severity failure;
    end loop;
    file_close(f_in);
    file_close(f_tgt);
    report "PASS: " & integer'image(N_IMG) & " images checked against targets.txt" severity note;
    stop;
    wait;
  end process;
end architecture;

-- Select this configuration to run the completed behavioral model.
configuration tb_ann_layer_behavioral_cfg of tb_ann_layer_behavioral is
  for test
    for dut : ann_layer
      use entity work.ann_layer(behavioral);
    end for;
  end for;
end configuration tb_ann_layer_behavioral_cfg;

-- Use the same file inputs and target checks with the dataflow model.
configuration tb_ann_layer_dataflow_cfg of tb_ann_layer_behavioral is
  for test
    for dut : ann_layer
      use entity work.ann_layer(dataflow);
    end for;
  end for;
end configuration tb_ann_layer_dataflow_cfg;
