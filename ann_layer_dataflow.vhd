library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

architecture dataflow of ann_layer is
  type state_type is (IDLE, LOAD_W, READ_IMG, COMPUTE, ACTIVATE, SEND_OUT);
  -- Stored weights, pixels, and results
  type weight_array is array (0 to N_OUT-1, 0 to N_IN) of signed(15 downto 0);
  type pixel_array is array (0 to N_IN-1) of unsigned(7 downto 0);
  type sum_array is array (0 to N_OUT-1) of signed(63 downto 0);
  type output_array is array (0 to N_OUT-1) of signed(15 downto 0);
  
  --Creates signals from the types above
  signal state : state_type := IDLE;
  signal weights : weight_array;
  signal pixels : pixel_array;
  -- Zero at startup
  signal sums, scaled : sum_array := (others => (others => '0'));
  signal activated, outputs : output_array;
  
  -- Current neuron and input positions
  signal neuron : integer range 0 to N_OUT-1 := 0;
  signal input_index : integer range 0 to N_IN := 0;
  signal pixel_index : integer range 0 to N_IN-1 := 0;
  signal weights_ready : boolean := false;
  -- False: multiply. true: add the saved product.
  signal add_product : boolean := false;
  -- One pair of inputs for the shared multiplier
  signal selected_weight : signed(15 downto 0);
  signal selected_pixel : signed(8 downto 0);
  signal product, product_reg : signed(24 downto 0);
  signal accumulator, next_sum : signed(63 downto 0);		 
  
begin
  -- Pick one weight and pixel at a time
  selected_weight <= weights(neuron, pixel_index);
  selected_pixel <= signed('0' & pixels(pixel_index)); -- Keep pixels positive

  -- The multiplier shared by every neuron
  product <= selected_weight * selected_pixel;

  -- Add the saved product to the running total. resize extends the product.
  next_sum <= accumulator + resize(product_reg, 64);

  -- One activation block per neuron
  -- Shift, then keep results between 0 and 32767
  activation : for j in 0 to N_OUT-1 generate
    scaled(j) <= shift_right(sums(j), 5);
    activated(j) <= to_signed(0, 16) when scaled(j) <= 0 else
                    to_signed(32767, 16) when scaled(j) > 32767 else
                    resize(scaled(j), 16);
  end generate;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        -- Clear progress and outputs, then reload weights after reset
        state <= IDLE;
        neuron <= 0;
        input_index <= 0;
        pixel_index <= 0;
        weights_ready <= false;
        add_product <= false;
        product_reg <= (others => '0');
        accumulator <= (others => '0');
        sums <= (others => (others => '0'));
        outputs <= (others => (others => '0'));
        out_valid <= '0';
        out_idx <= (others => '0');
        dout <= (others => '0');
        done <= '0';
      else
        -- Only SEND_OUT marks an output as ready
        out_valid <= '0';
        case state is
          when IDLE =>
            -- Wait for a new job
            if start = '1' then
              done <= '0';
              neuron <= 0;
              input_index <= 0;
              pixel_index <= 0;
              add_product <= false;
              -- Mode 0: load weights. mode 1: use them.
              if mode = '0' then
                weights_ready <= false;
                state <= LOAD_W;
              elsif mode = '1' then
                -- No inference until all weights are loaded
                assert weights_ready
                  report "Load all weights and biases before starting inference"
                  severity failure;
                if weights_ready then
                  state <= READ_IMG;
                end if;
              end if;
            end if;

          when LOAD_W =>
            -- Weights first, then bias. skip clocks without valid data
            if in_valid = '1' then
              weights(neuron, input_index) <= signed(din);
              if input_index = N_IN then
                -- Bias received, moves to the next neuron
                input_index <= 0;
                if neuron = N_OUT-1 then
                  -- Last bias
                  weights_ready <= true;
                  done <= '1';
                  state <= IDLE;
                else
                  neuron <= neuron + 1;
                end if;
              else
                input_index <= input_index + 1;
              end if;
            end if;

          when READ_IMG =>
            -- Save each pixel from the low eight bits
            if in_valid = '1' then
              pixels(input_index) <= unsigned(din(7 downto 0));
              if input_index = N_IN-1 then
                -- First neuron's bias times 256, using a shift
                accumulator <= shift_left(resize(weights(0, N_IN), 64), 8);
                state <= COMPUTE;
              else
                input_index <= input_index + 1;
              end if;
            end if;

          when COMPUTE =>
            -- Two clocks per pixel. Multiplies, then adds.
            if not add_product then
              -- Save this pair's product
              product_reg <= product;
              add_product <= true;
            else
              add_product <= false;
              if pixel_index = N_IN-1 then
                -- Last pixel and save the full neuron sum
                sums(neuron) <= next_sum;
                pixel_index <= 0;
                if neuron = N_OUT-1 then
                  state <= ACTIVATE;
                else
                  neuron <= neuron + 1;
                  accumulator <= shift_left(resize(weights(neuron + 1, N_IN), 64), 8);
                end if;
              else
                -- Add this product, then select the next pixel
                accumulator <= next_sum;
                pixel_index <= pixel_index + 1;
              end if;
            end if;

          when ACTIVATE =>
            -- Save all activation results on their own clock cycle
            outputs <= activated;
            neuron <= 0;
            state <= SEND_OUT;

          when SEND_OUT =>
            -- One result per clock with its neuron number
            out_valid <= '1';
            out_idx <= std_logic_vector(to_unsigned(neuron, 4));
            dout <= std_logic_vector(outputs(neuron));
            if neuron = N_OUT-1 then
              -- Last result kept done high until the next start
              done <= '1';
              state <= IDLE;
            else
              neuron <= neuron + 1;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture dataflow;
