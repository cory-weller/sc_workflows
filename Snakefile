#!/usr/bin/env python3

from pathlib import Path
from snakemake.utils import min_version
import yaml
 
min_version("9.0")


from sc_workflows.scripts.helpers import DotDict

# Make more easily-accessible dicts
config = DotDict(config)
slurm = config.slurm
cellranger = config.cellranger
cellbender = config.cellbender
qc = config.qc
qc_extract = config.qc_extract
cellsnp = config.cellsnp
pileup = config.pileup
vireo = config.vireo
preprocess = config.preprocess
scanpy_single = config.scanpy_single

# Set environment variables to be passed to rules
os.environ["APPTAINER_BINDPATH"] = config.apptainer.binds
os.environ["APPTAINER_CACHEDIR"] = config.apptainer.cache
envvars:
    'APPTAINER_BINDPATH',
    'APPTAINER_CACHEDIR'

rule get_synapse_metadata:
    """
    Iterates over synapse IDs defined in config.yaml, recursively,
    retrieving file metadata and writing to separate metadata.tsv files.
    Outputs metadata in nested directories, reflecting file structure on synapse.
    Requires a synapse authentication token, its location defined in config.yaml
    """
    output: metadata_file = config.synapse.metadata_file
    conda: 'envs/python-env.yaml'
    params:
        clobber = config.synapse.clobber,
        tokenfile = config.synapse.tokenfile,
        datasets = config.synapse.datasets,
    script: 'scripts/get_synapse_metadata.py'



rule download_synapse_data:
    """
    Iterates over the combined metadata folder. For every file, in the list,
    if the file does not exist: it is downloaded using synapse get.
    If the file exists,
        If file.md5 has not been generated, it is generated.
        file.md5 is compared to the metadata table.
        if the md5 values do not match,
            the file and file.md5 are deleted.
            The bad file is logged as an error.
    Only if no errors occur does .download-check get generated.
    """
    input: metadata_file = config.synapse.metadata_file
    output: touchfile='.download_data.done'
    conda: 'envs/python-env.yaml'
    params:
        clobber = config.synapse.clobber,
        tokenfile = config.synapse.tokenfile,
    script: 'scripts/download_synapse_data.py'

rule build_library_csv:
    input: config.preprocess.reads_organized + '/{ID}/rename.done'
    output: config.cellranger.dir + '/{ID}/libraries.csv'
    shell:
        '''
        echo "fastqs,sample,library_type," > {output}
        dir_name=$(readlink -e {input})
        echo "$dir_name,sample,Gene Expression," >> {output}
        '''

rule run_cellranger:
    input: csv = cellranger.dir + '/{library}/libraries.csv'
    output: bam = cellranger.dir + '/{library}/possorted_genome_bam.bam',
            raw_h5= cellranger.dir + '/{library}/raw_feature_bc_matrix.h5'
    envmodules: cellranger.module
    params:
        create_bam = cellranger.create_bam,
        transcriptome = cellranger.transcriptome,
        scratch = slurm.scratch_dir,
        mem_gb = int(cellranger.mem_mb / 1100),
        chemistry = 'auto'
    resources:
        slurm_partition = slurm.norm_partition,
        gres = f"lscratch:{cellranger.scratch_gb}",
        cpus_per_task= cellranger.cpus_per_task,
        mem_mb= cellranger.mem_mb,
        runtime= cellranger.runtime,
    script: 'scripts/cellranger.sh'

# rule run_cellbender:
#     input: raw_h5=cellranger.dir + '/{library}/raw_feature_bc_matrix.h5'
#     output: filtered= cellbender.dir + '/{library}/output_filtered.h5'
#     resources:
#         slurm_partition = slurm.gpu_partition,
#         gres = f"lscratch:{cellbender.scratch_gb}",
#         slurm_extra = slurm.gpu_extra,
#         cpus_per_task= cellbender.cpus_per_task,
#         mem_mb= cellbender.mem_mb,
#         runtime= cellbender.runtime,
#     params:
#         scratch=slurm.scratch_dir
#     script: 'scripts/cellbender.sh'


rule cellbender_apptainer:
    input: raw_h5=cellranger.dir + '/{library}/raw_feature_bc_matrix.h5',
            cellbender_image_file = cellbender.apptainer
    output: filtered=cellbender.dir + '/{library}/output_filtered.h5'
    container: config.apptainer.cellbender
    resources:
        slurm_partition = slurm.card_patition,
        gres = f"lscratch:{cellbender.scratch_gb}",
        slurm_extra = slurm.nia_extra,
        cpus_per_task= cellbender.cpus_per_task,
        mem_mb= cellbender.mem_mb,
        runtime= cellbender.runtime,
    envmodules: 'apptainer/1.4.5'
    params:
        scratch=slurm.scratch_dir,
        cellbender_sif=cellbender.apptainer,
    script: 'scripts/apptainer_cellbender.sh'


rule qc_barcodes:
    '''
    generates a list of qc-acceptable barcodes for subsetting prior to freemuxlet
    '''
    input: cellbenderh5=cellbender.dir + '/{library}/output_filtered.h5'
    output: good_bcs=cellbender.dir + '/{library}/qc-barcodes.txt'
    container: config.apptainer.python
    group: 'qc_serial'
    threads: 2
    params:
        genes_min = qc.genes_min,
        mito_max = qc.mito_max,
        ribo_max = qc.ribo_max,
        doublet_max = qc.doublet_max
    resources:
        mem_mb = qc.mem_mb,
        serial_slot = 1,
        cpus_per_task = 1
    script: 'scripts/qc-barcodes.py'

# rule qc_cellbenderh5:
#     '''
#     generates a list of qc-acceptable barcodes
#     '''
#     input: cellbenderh5=cellbender.dir + '/{library}/output_filtered.h5'
#     conda: 'envs/python-env.yaml'
#     group: 'qc_serial'
#     threads: 2
#     params:
#         genes_min = qc.genes_min,
#         mito_max = qc.mito_max,
#         ribo_max = qc.ribo_max,
#         doublet_max = qc.doublet_max
#     resources:
#         mem_mb = qc.mem_mb,
#         serial_slot = 1,
#         cpus_per_task = 1
#     script: 'scripts/qc-cellbenderh5.py'

# rule download_10x_subset_binary:
#     '''
#     downloads subset-bam_linux from github
#     '''
#     output: tenx_subset_binary=cellbender.dir + '/subset-bam_linux'
#     params: link = 'https://github.com/10XGenomics/subset-bam/releases/download/v1.1.0/subset-bam_linux'
#     shell:
#         '''
#         wget -P {config.cellbender.dir}/ {params.link} 
#         chmod +x {output}
#         '''

rule extract_qc_barcodes:
    '''
    subsets 10x bam to only barcodes in provided text input
    '''
    input: 
        bam = cellranger.dir + '/{library}/possorted_genome_bam.bam',
        good_bcs=cellbender.dir + '/{library}/qc-barcodes.txt',
    output:
        qc_bam = cellranger.dir + '_QC/{library}/possorted_genome_bam.bam'
    container: config.apptainer.tenxsubset
    params:
        scratch=slurm.scratch_dir,
    resources:
        gres            = f"lscratch:{cellbender.scratch_gb}",
        cpus_per_task   = qc_extract.cpus_per_task,
        mem_mb          = qc_extract.mem_mb,
        runtime         = qc_extract.runtime,
        slurm_partition       = qc_extract.partition
    script: "scripts/extract_qc_barcodes.sh"

rule pileup_qc_bam:
    '''
    Generates library-specific VCF for subsetting bam
    ~60 min runtime with 12 cpu
    '''
    input: bam=cellranger.dir + '_QC/{library}/possorted_genome_bam.bam'
    output: vcf=config.data_dir + '/FREEMUXLET/{library}/ALL_AF_qc_bam.vcf.gz'
    params:
        REF_FASTA=cellranger.fasta,
        scratch=slurm.scratch_dir,
    container: config.apptainer.python
    resources:
        gres            = f"lscratch:{pileup.scratch_gb}",
        cpus_per_task   = pileup.cpus_per_task,
        mem_mb          = pileup.mem_mb,
        runtime         = pileup.runtime,
        slurm_partition       = pileup.partition
    script: 'scripts/pileup.sh'


rule download_variants:
    '''
    downloads hg38 list of 7.4M SNPs with minor allele frequency (MAF) > 0.05
    Checks expected md5 and deletes file if it doesn't match
    If this fails to download the complete file, retrieve it manually and place in the DATA/ directory.
    '''
    output: variant_vcf=config.data_dir + '/genome1K.phase3.SNP_AF5e2.chr1toX.hg38.vcf.gz'
    params: link = 'https://sourceforge.net/projects/cellsnp/files/SNPlist/genome1K.phase3.SNP_AF5e2.chr1toX.hg38.vcf.gz',
            md5='0666c9a3f5ee36e634c343c6fddfa299'
    shell:
        '''
        wget -O tmp_vcf {params.link}
        
        if ! echo "{params.md5} tmp_vcf" | md5sum --check --status; then
            rm -f tmp_vcf
        echo "Hash mismatch. Deleted {output}."
        else
            mv tmp_vcf {output}
        fi
        '''

rule cellsnplite:
    '''
    generates pileup for 10x data
    Mode 2a: droplet based single cells without given SNPs (infer variants from pileup)
    '''
    input: 
        qc_bam = cellranger.dir + '_QC/{library}/possorted_genome_bam.bam',
        variant_vcf=config.data_dir + '/genome1K.phase3.SNP_AF5e2.chr1toX.hg38.vcf.gz',
        good_bcs=cellbender.dir + '/{library}/qc-barcodes.txt'
    output:
        vcf = cellranger.dir + '_QC/{library}/cellSNP/cellSNP.cells.sorted.vcf.gz'
    container: config.apptainer.python
    params:
        scratch=slurm.scratch_dir,
        min_MAF=0.1,
        min_count=20
    resources:
        gres            = f"lscratch:{cellsnp.scratch_gb}",
        cpus_per_task   = cellsnp.cpus_per_task,
        mem_mb          = cellsnp.mem_mb,
        runtime         = cellsnp.runtime,
        slurm_partition = cellsnp.partition
    script: 'scripts/cellsnp-lite.sh'

rule concat_anndata:
    '''
    combines anndata objects into a single large object
    '''
    input: []   # define using _with_ keyword
    output: []  # define using _with_ keyword
    container: config.apptainer.python
    resources:
        mem_mb          = 700000
    script: 'scripts/concat-anndata.py'

# rule sort_cellsnp:
#     '''
#     Sorts cellsnp vcf so it can be used with Vireo
#     Not needed; sorting incorporated into the cellsnp-lite rule
#     '''
#     input: 
#         cellranger.dir + '_QC/{library}/cellSNP/cellSNP.cells.vcf.gz',
#     output:
#         vcf = cellranger.dir + '_QC/{library}/cellSNP/cellSNP.cells.sorted.vcf.gz',
#         index = cellranger.dir + '_QC/{library}/cellSNP/cellSNP.cells.sorted.vcf.gz.tbi',
#     conda: 'envs/python-env.yaml'
#     params:
#         scratch=slurm.scratch_dir,
#     resources:
#         gres                = f"lscratch:{vireo.scratch_gb}",
#         cpus_per_task       = 1,
#         mem_mb              = 30000,
#         runtime             = '2h',
#     shell:
#         '''
#         bcftools sort {input} -T {params.scratch}/ -O z -o {output.vcf}
#         bcftools index -t {output.vcf}
# #         '''

# rule vireo:
#     '''
#     Demultiplexes cellsnp-lite genotype calls per cell barcode.
#     Runs assuming the provided donor list for each pool is accurate.
#     '''
#     input: 
#         genotypes_vcf = vireo.dir + '/genotypes.snps.transcriptome.vcf.gz',
#         index = vireo.dir + '/genotypes.vcf.gz.tbi',
#         cellsnp_vcf = cellranger.dir + '_QC/{library}/cellSNP/cellSNP.cells.sorted.vcf.gz',
#         donor_list = config.preprocess.reads_organized + '/{library}/provided_sample_list.txt'
#     output:
#         out=config.vireo.dir +'/{library}/chunk_{chunk}/donor_ids.tsv'
#     conda: 'envs/python-env.yaml'
#     params:
#         scratch=slurm.scratch_dir,
#         chunks=vireo.chunks
#     resources:
#         gres                = f"lscratch:{vireo.scratch_gb}",
#         cpus_per_task       = vireo.cpus_per_task,
#         mem_mb              = vireo.mem_mb,
#         runtime             = vireo.runtime,
#         slurm_partition     = vireo.partition
#     script: 'scripts/vireo.sh'

rule vireo_single:
    '''
    generates pileup for 10x data
    Mode 2a: droplet based single cells without given SNPs (infer variants from pileup)
    '''
    input: 
        genotypes_vcf = vireo.dir + '/genotypes.transcriptome.snps.vcf.gz',
        cellsnp_vcf = cellranger.dir + '_QC/{library}/cellSNP/cellSNP.cells.sorted.vcf.gz',
        donor_list = preprocess.reads_organized + '/{library}/provided_sample_list_renamed.txt'
    output:
        out=config.vireo.dir +'/{library}/vireo/donor_ids.tsv'
    container: config.apptainer.python
    params:
        scratch=slurm.scratch_dir,
    resources:
        gres                = f"lscratch:{vireo.scratch_gb}",
        cpus_per_task       = vireo.cpus_per_task,
        mem_mb              = vireo.mem_mb,
        runtime             = vireo.runtime,
        slurm_partition     = vireo.partition
    script: 'scripts/vireo_single.sh'

rule assign_cell_donors:
    '''
    Filters out cells that are below a certain threshold of the demultiplexed proportion
    '''
    input:
        demux_assignment = vireo.dir + '/{library}/vireo/donor_ids.tsv',
        demux_summary = vireo.dir + '/{library}/vireo/summary.tsv',
        in_h5 = cellbender.dir + '/{library}/output_filtered.h5'
    output:
        out_h5 = cellbender.dir + '/{library}/demux_cells.h5'
    container: config.apptainer.python
    params:
        min_fraction = vireo.min_fraction,
        min_cells = vireo.min_cells,
        max_doublet_LL = vireo.max_doublet_LL
    resources:
        cpus_per_task = scanpy_single.cpus_per_task,
        mem_mb = scanpy_single.mem_mb,
        runtime = scanpy_single.runtime,
        partition = scanpy_single.partition,
    group:
        'assign_donors'
    script: 'scripts/assign_cell_donors.py'