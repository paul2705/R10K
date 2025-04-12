
 extern SV_STRING decode_inst(/* INPUT */int inst);

 extern void open_pipeline_output_file(/* INPUT */const char* file_name);

 extern void print_header();

 extern void print_custom_data();

 extern void print_cycles(/* INPUT */int clock_count);

 extern void print_stage(/* INPUT */int inst, /* INPUT */int npc, /* INPUT */int valid_inst, /* INPUT */int taken);

 extern void print_retire(/* INPUT */int free_tag, /* INPUT */int retire_valid);

 extern void print_reg(/* INPUT */int wb_data, /* INPUT */int wb_idx, /* INPUT */int wb_en);

 extern void print_membus(/* INPUT */int proc2mem_command, /* INPUT */int proc2mem_addr, /* INPUT */int proc2mem_data_hi, /* INPUT */int proc2mem_data_lo);

 extern void close_pipeline_output_file();
