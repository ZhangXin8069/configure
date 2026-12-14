/public/home/huzhch_p/env_pyquda.sh  quda的环境

/public/home/huzhch_p/test/C2_Pion/main_pion_C2.py
这是一个multigrid --> c2的算例

'''
#!/bin/bash

module purge
module load compiler/cmake/3.23.3
module load compiler/intel/2017.5.239
module load mpi/hpcx/2.11.0/intel-2017.5.239
module load apps/git/2.30.2
# module load compiler/dtk/24.04.1
# source /public/home/huzhch_p/application/dtk-24.04/env.sh
module load compiler/dtk/25.04.4



export CC=clang
export CXX=clang++
GPU_TARGET=gfx906

# export QUDA_PATH="/public/home/huzhch_p/application/Build-USQCD-SciDAC/scidac/public/home/huzhch/applications/Build-USQCD-SciDAC/scidac/build/pyquda-gfx906/"    #
# export QUDA_PATH="/public/home/huzhch_p/application/Build-USQCD-SciDAC/scidac/build/pyquda-gfx906/"
export QUDA_PATH="/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906"   #JiangXY 2026.04.01
'''
