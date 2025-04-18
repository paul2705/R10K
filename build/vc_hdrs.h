#ifndef _VC_HDRS_H
#define _VC_HDRS_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdio.h>
#include <dlfcn.h>
#include "svdpi.h"

#ifdef __cplusplus
extern "C" {
#endif

#ifndef _VC_TYPES_
#define _VC_TYPES_
/* common definitions shared with DirectC.h */

typedef unsigned int U;
typedef unsigned char UB;
typedef unsigned char scalar;
typedef struct { U c; U d;} vec32;

#define scalar_0 0
#define scalar_1 1
#define scalar_z 2
#define scalar_x 3

extern long long int ConvUP2LLI(U* a);
extern void ConvLLI2UP(long long int a1, U* a2);
extern long long int GetLLIresult();
extern void StoreLLIresult(const unsigned int* data);
typedef struct VeriC_Descriptor *vc_handle;

#ifndef SV_3_COMPATIBILITY
#define SV_STRING const char*
#else
#define SV_STRING char*
#endif

#endif /* _VC_TYPES_ */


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

#ifdef __cplusplus
}
#endif


#endif //#ifndef _VC_HDRS_H

