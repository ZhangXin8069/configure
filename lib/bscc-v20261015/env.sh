## MODULE
# `module` 是 Environment Modules 提供的 shell 函数，登录 bash 由 profile 定义并导出为
# BASH_FUNC_module；zsh 不导入 bash 导出函数，非登录 shell 也可能缺失，导致下方命令报
# command not found。该发行版（5.2.0）没有 init/zsh，init/sh 与 zsh 兼容（已实测）。
if ! command -v module >/dev/null 2>&1; then
    _modules_home=${MODULESHOME:-/home/bingxing2/apps/tools/modules}
    [ -r "${_modules_home}/init/sh" ] && . "${_modules_home}/init/sh"
    unset _modules_home
fi
module purge
module load compilers/gcc/11.3.0 compilers/cuda/12.4 cudnn/8.9.5.29_cuda12.x nccl/2.26.5-1_cuda12.4 curl/8.7.1 openssl/3.3.0 git/2.45.1 git-lfs/3.5.1 mpi/openmpi4.1.5-gcc11.3.0-cuda12.4
module list

## GIT & SSH
# cd ${HOME}
# git config --global user.name "zhangxin"
# git config --global user.email "zhangxin8069@qq.com"
# ssh-keygen -t ed25519 -C "zhangxin8069@qq.com"
# eval "$(ssh-agent -s)"
# ssh-add ~/.ssh/id_ed25519
# echo -e "id_rsa.pub:\n"
# cat ~/.ssh/id_ed25519.pub
# echo -e "\nput this to gitee's ssh.then run\"ssh -T git@gitlab.itp.ac.cn\""
# git clone git@gitlab.itp.ac.cn:zhangxin8069/configure.git
# git clone git@gitlab.itp.ac.cn:zhangxin8069/PyQCU.git
# source ./env.sh
# sh_init.sh

## BUILD LIBRARIES DIR
# mkdir -p ${HOME}/lib

## CONDA
# /home/bingxing2/apps/anaconda/2021.11
# >>> conda initialize >>>
# !! Contents within this block are managed by 'conda init' !!
__conda_setup="$('/home/bingxing2/apps/anaconda/2021.11/bin/conda' 'shell.bash' 'hook' 2>/dev/null)"
if [ $? -eq 0 ]; then
    eval "$__conda_setup"
else
    if [ -f "/home/bingxing2/apps/anaconda/2021.11/etc/profile.d/conda.sh" ]; then
        . "/home/bingxing2/apps/anaconda/2021.11/etc/profile.d/conda.sh"
    else
        export PATH="/home/bingxing2/apps/anaconda/2021.11/bin:${PATH}"
    fi
fi
unset __conda_setup
# <<< conda initialize <<<
# conda create --name qcu python=3.11.10 cmake autoconf automake libtool wget
conda activate qcu
# conda install -c conda-forge btop
# conda deactivate
# conda env remove -n qcu

## HTOP
# git clone https://gitlab.itp.ac.cn/zhangxin8069/htop.git
# ./autogen.sh
# ./configure --prefix=${HOME}/lib/htop
# make -j8
export PATH=${HOME}/lib/htop:${PATH}

## TORCH
# pip install /home/bingxing2/apps/package/pytorch/2.7.0-cu124_cp311/torch-2.7.0+cu124-cp311-cp311-linux_aarch64.whl -i https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple --verbose

## PYTHON PACKAGES
# pip install scipy cython matplotlib opt_einsum psutil -i https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple --verbose

## HDF5 & MPI4PY & H5PY & CUPY
# wget https://github.com/HDFGroup/hdf5/releases/download/hdf5-1_14_2/hdf5-1_14_2.tar.gz
# tar -xzf hdf5-1_14_2.tar.gz
# CC=mpicc CXX=mpicxx FC=mpif90 ./configure --prefix=${HOME}/lib/hdfsrc --enable-parallel --enable-shared --enable-hl --enable-build-hl-shared
# make -j$(nproc)
# make install
# cp ./hl/src/hdf5_hl* include/
# cp ./hl/src/.libs/libhdf5_hl* lib
export HDF5_DIR=${HOME}/lib/hdfsrc
export PATH=${HOME}/lib/hdfsrc/bin:${PATH}
export HDF5_INCLUDE_PATH=${HOME}/lib/hdfsrc/include
export LD_LIBRARY_PATH=${HOME}/lib/hdfsrc/lib:${LD_LIBRARY_PATH}
export HDF5_MPI="ON"
# # export CFLAGS="-I/path/to/include"
export MPI_INCLUDE_PATH=$(dirname $(which mpirun))/../include
export CUDA_INCLUDE_PATH=${CUDA_HOME}/include
# export CFLAGS="-I${CUDA_INCLUDE_PATH} -I${MPI_INCLUDE_PATH} -I${HDF5_INCLUDE_PATH} -I${HDF5_DIR}/hl/src"
# # export LDFLAGS="-L/path/to/lib"
# export LDFLAGS="-L${LD_LIBRARY_PATH}"
# pip install --no-binary=mpi4py mpi4py -i https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple --verbose
# pip install --no-binary=h5py h5py -i https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple --verbose
# pip install --only-binary=:all: cupy-cuda12x==14.2.0 -i https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple --verbose

## QUDA / PYQUDA
# QUDA must be pinned before PyQCU/env.sh so its QUDA branch keeps this tree
# instead of falling back to data/quda-sm70-install (absent here). The a100 tree
# is the only one in this checkout with include/ + lib/libquda.so (QUDA 1.1.0).
export QUDA_INSTALL=${QUDA_INSTALL:-${HOME}/PyQCU/data/quda-a100-install}
export QUDA_PATH=${QUDA_INSTALL}

## PYQCU
[ -r "${HOME}/PyQCU/env.sh" ] && source "${HOME}/PyQCU/env.sh"

# PyQUDA 0.10.54 is installed into the active env from source against the tree
# above (QUDA_PATH at build time bakes its lib dir into RPATH). Do NOT put
# ~/lib/PyQuda-master on PYTHONPATH: that is the 0.3.2 checkout, and it shadows
# the wheel while exposing neither pyquda.dirac nor LatticeInfo, which every
# driver under pyqcu/testing/{pyquda,quda} imports.
