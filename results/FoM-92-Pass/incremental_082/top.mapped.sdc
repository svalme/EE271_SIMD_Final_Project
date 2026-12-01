###################################################################

# Created by write_sdc on Tue Dec  1 10:03:47 2026

###################################################################
set sdc_version 2.1

set_units -time ns -resistance MOhm -capacitance fF -voltage V -current mA
set_wire_load_mode top
set_wire_load_model -name 1K_hvratio_1_4 -library NangateOpenCellLibrary
set_max_area 1.0e+06
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports clk]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[6]}]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[5]}]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[4]}]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[3]}]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[2]}]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[1]}]
set_driving_cell -lib_cell INV_X1 -pin ZN [get_ports {instruction_count[0]}]
set_max_fanout 4 [get_ports clk]
set_max_fanout 4 [get_ports rst_n]
set_max_fanout 4 [get_ports {instruction_count[6]}]
set_max_fanout 4 [get_ports {instruction_count[5]}]
set_max_fanout 4 [get_ports {instruction_count[4]}]
set_max_fanout 4 [get_ports {instruction_count[3]}]
set_max_fanout 4 [get_ports {instruction_count[2]}]
set_max_fanout 4 [get_ports {instruction_count[1]}]
set_max_fanout 4 [get_ports {instruction_count[0]}]
create_clock [get_ports clk]  -period 0.82  -waveform {0 0.41}
set_input_delay -clock clk  0  [get_ports {instruction_count[6]}]
set_input_delay -clock clk  0  [get_ports {instruction_count[5]}]
set_input_delay -clock clk  0  [get_ports {instruction_count[4]}]
set_input_delay -clock clk  0  [get_ports {instruction_count[3]}]
set_input_delay -clock clk  0  [get_ports {instruction_count[2]}]
set_input_delay -clock clk  0  [get_ports {instruction_count[1]}]
set_input_delay -clock clk  0  [get_ports {instruction_count[0]}]
