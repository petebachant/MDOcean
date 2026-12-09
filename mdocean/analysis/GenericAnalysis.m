classdef (Abstract) GenericAnalysis < handle
    %GENERICANALYSIS Abstract class for MDOcean analyses
    %   Handles saving and loading of intermediate results, figures, and tables.

    properties
        p
        b
        fig_array
        tab_array_display
        tab_array_latex
        tab_firstrows
        tab_colspecs
        intermed_result_struct % all results needed to debug and make plots
        end_result_struct % only summary end results for latex output or tests
        output_folder
        analysis_outputs
        postpro_outputs
        extra_analysis_inputs = {'./mdocean/inputs/validation/RM3-CBS.xlsx'} % non-code data inputs for calkit analysis stage
        extra_analysis_outputs = {} % non-code extra outputs beyond intermed.mat for calkit analysis stage
        extra_postpro_inputs = {'./mdocean/inputs/validation/RM3-CBS.xlsx'} % non-code data inputs for calkit postpro stage
        extra_postpro_outputs = {} % non-code extra outputs for calkit postpro stage
    end
    properties (Abstract)
        fig_names
        tab_names
    end

    methods (Abstract, Static)

        intermed_result_struct = analysis_fcn(p,b);

        [fig_array,...
         tab_array_display,...
         tab_array_latex,...
         end_result_struct,...
         tab_firstrows,...
         tab_colspecs] = post_process_fcn(intermed_result_struct);

    end

    methods
        function obj = GenericAnalysis(p,b)
            output_folder_rel = ['results' filesep class(obj)]; % relative to MDOcean folder
            MDOcean_folder = fileparts(fileparts(fileparts(mfilename('fullpath')))); % absolute path
            obj.output_folder = fullfile(MDOcean_folder, output_folder_rel); % absolute path
            if ~isfolder(obj.output_folder)
                mkdir(obj.output_folder)
            end
            if nargin > 0
                obj.p = p;
            else
                obj.p = parameters();
            end
            if nargin > 1
                obj.b = b;
            else
                if isfile('var_bounds.mat')
                    obj.b = load('var_bounds.mat').b;
                else
                    obj.b = var_bounds();
                end
            end
            
            obj.analysis_outputs = {[output_folder_rel, filesep, 'intermed.mat']};

            obj.postpro_outputs  = strcat(output_folder_rel,...
                filesep, [strcat(obj.fig_names,'.pdf') ...
                          strcat(obj.fig_names,'.fig') ...
                          strcat(obj.tab_names,'.tex') ...
                          'end.mat' ...
                          'end.json']);
        end
        function write_calkit_lists(obj, folder)
            %WRITE_CALKIT_LISTS Write this analysis's non-code inputs and
            %   its outputs as JSON lists in folder/<class name>, which the
            %   pipeline's analysis and postpro stages read with
            %   inputs_from_file and outputs_from_file in calkit.yaml.
            folder = fullfile(folder, class(obj));
            if ~isfolder(folder)
                mkdir(folder)
            end
            % every analysis makes these, so calkit.yaml lists them itself
            shared = endsWith(obj.postpro_outputs, {'end.mat', 'end.json'});
            lists = {'analysis-inputs',  obj.extra_analysis_inputs; ...
                     'analysis-outputs', obj.extra_analysis_outputs; ...
                     'postpro-inputs',   obj.extra_postpro_inputs; ...
                     'postpro-outputs',  [obj.postpro_outputs(~shared), ...
                                          obj.extra_postpro_outputs]};
            for i = 1:size(lists, 1)
                paths = regexprep(strrep(lists{i,2}, '\', '/'), '^\./', '');
                entries = cell(1, numel(paths));
                for j = 1:numel(paths)
                    % small text outputs are kept in git, the rest in DVC
                    if endsWith(lists{i,1}, 'outputs') && endsWith(paths{j}, {'.tex', '.json'})
                        entries{j} = struct('path', paths{j}, 'storage', 'git');
                    else
                        entries{j} = paths{j};
                    end
                end
                writelines(jsonencode(entries, 'PrettyPrint', true), ...
                           fullfile(folder, [lists{i,1} '.json']));
            end
        end

        function obj = run_analysis(obj)
            original_folder = pwd;
            mdocean_folder = fileparts(fileparts(mfilename('fullpath')));
            cleanup_obj = onCleanup(@() cd(original_folder)); %#ok<NASGU>
            cd(mdocean_folder);
            t = tic;
            intermed_result_struct = obj.analysis_fcn(obj.p, obj.b);
            intermed_result_struct.analysis_time = toc(t);
            obj.intermed_result_struct = intermed_result_struct;
            obj.save_intermed_results();
        end

        function obj = run_post_process(obj)
            original_folder = pwd;
            mdocean_folder = fileparts(fileparts(mfilename('fullpath')));
            cleanup_obj = onCleanup(@() cd(original_folder)); %#ok<NASGU>
            cd(mdocean_folder);
            t = tic;
            [obj.fig_array,...
                obj.tab_array_display,...
                obj.tab_array_latex,...
                end_result_struct,...
                obj.tab_firstrows,...
                obj.tab_colspecs] = obj.post_process_fcn(obj.intermed_result_struct);
            end_result_struct.postpro_time = toc(t);
            end_result_struct.analysis_time = obj.intermed_result_struct.analysis_time;
            obj.end_result_struct = end_result_struct;

            obj.fig_array = obj.validate_figs(obj.fig_array);

            obj.save_figs();
            obj.save_tabs();
            obj.save_end_results();
        end

        function obj = load_intermed_results(obj)
            fname = [obj.output_folder filesep 'intermed.mat'];
            if ~isfile(fname)
                error('No intermediate results file found. Run analysis first.')
            end
            s = load(fname);
            d = dir([obj.output_folder filesep 'intermed_*.fig']);
            fnames = {d.name};
            tokens = regexp(fnames, 'intermed_(.+?)_(\d+).fig', 'tokens');
            [var_names,~,idx] = unique(cellfun(@(t) t{1}{1}, tokens, 'UniformOutput', false));
            for i=1:length(var_names)
                var_name = var_names{i};
                fig_idxs = extractBetween(fnames(idx==i), ['intermed_' var_name '_'], '.fig');
                fig_idxs = str2double(fig_idxs);
                fig_vec = gobjects(1,length(fig_idxs));
                for j=1:length(fig_idxs)
                    fig_name = ['intermed_' var_name '_' num2str(fig_idxs(j)) '.fig'];
                    fig_path = [obj.output_folder filesep fig_name];
                    try
                        fig_handle = openfig(fig_path, 'invisible');
                        if isfield(fig_handle.UserData, 'Position')
                            fig_handle.Position(3:4) = fig_handle.UserData.Position;
                        end
                        fig_vec(j) = fig_handle;
                    catch
                        warning(['Could not load figure: ' fig_path])
                    end
                end
                s.(var_name) = fig_vec;
            end
            obj.intermed_result_struct = s;
        end

        function save_intermed_results(obj)
            s = obj.intermed_result_struct;
            fn = fieldnames(s);
            
            for i=1:length(fn)
                if any(isgraphics(s.(fn{i})) & isa(s.(fn{i}),'matlab.ui.Figure'))
                    figs = s.(fn{i});
                        for j=1:length(figs)
                            fig = figs(j);
                            fig = check_fig_size(fig);
                            savefig(fig, [obj.output_folder filesep 'intermed_', fn{i}, '_', num2str(j), '.fig'])
                        end
                    s = rmfield(s, fn{i});
                end
            end
            save([obj.output_folder filesep 'intermed'], '-struct', 's')
        end

        function save_end_results(obj)
            s =  obj.end_result_struct;
            fname = [obj.output_folder filesep 'end'];
            save(fname,'-struct', 's')
            json = jsonencode(s,PrettyPrint=true);
            writelines(json, [fname '.json']);
        end

        function save_figs(obj)
            for i=1:length(obj.fig_names)
                fig = obj.fig_array(i);
                save_fig_with_diagnostic(fig, obj.fig_names{i}, obj.output_folder)
            end
        end
        
        function save_tabs(obj)
            for i=1:length(obj.tab_names)
                tab = obj.tab_array_latex{i};
                fname = [obj.output_folder filesep obj.tab_names{i}];
                colspec = obj.tab_colspecs{i};
                firstrow = obj.tab_firstrows{i};
                table2latex(tab,fname,colspec,firstrow)
            end
        end

        function obj = run_all_from_analysis(obj)
            obj = obj.run_analysis();
            obj = obj.run_post_process();
        end

        function obj = run_all_from_load(obj)
            obj = obj.load_intermed_results();
            obj = obj.run_post_process();
        end

        function obj = run_analysis_from_load_if_possible(obj)
            if isfile([obj.output_folder filesep 'intermed.mat'])
                obj = obj.load_intermed_results();
            else
                obj = obj.run_analysis();
            end
        end

        function obj = run_all_from_load_if_possible(obj)
            if obj.postpro_outputs_exist()
                obj = obj.load_postpro_results();
            else
                obj = obj.run_analysis_from_load_if_possible();
                obj = obj.run_post_process();
            end
        end

        function tf_2 = postpro_outputs_exist(obj)
            fig_paths = {};
            tab_paths = {};
            if ~isempty(obj.fig_names)
                fig_paths = fullfile(obj.output_folder, strcat(obj.fig_names, '.pdf'));
            end
            if ~isempty(obj.tab_names)
                tab_paths = fullfile(obj.output_folder, strcat(obj.tab_names, '.tex'));
            end
            required = [{fullfile(obj.output_folder, 'intermed.mat')}, ...
                        {fullfile(obj.output_folder, 'end.mat')}, ...
                        fig_paths, ...
                        tab_paths];
            tf = all(cellfun(@isfile, required));
            % force rerun of postpro if there are any tables, 
            % since tables are only saved as tex and aren't recoverable
            tf_2 = tf && isempty(obj.tab_names);
        end

        function obj = load_postpro_results(obj)
            obj = obj.load_intermed_results();

            s = load(fullfile(obj.output_folder, 'end.mat'));
            obj.end_result_struct = s;

            num_figs = length(obj.fig_names);
            fig_array = gobjects(1, num_figs);
            for i = 1:num_figs
                fig_path = fullfile(obj.output_folder, [obj.fig_names{i} '.fig']);
                try
                    fig_handle = openfig(fig_path, 'invisible');
                    if ishghandle(fig_handle) ...
                            && isstruct(fig_handle.UserData) ...
                            && isfield(fig_handle.UserData, 'Position') ...
                            && numel(fig_handle.UserData.Position) == 2
                        fig_handle.Position(3:4) = fig_handle.UserData.Position;
                    end
                    fig_array(i) = fig_handle;
                catch err
                    warning('Failed to load cached figure from %s: %s.', fig_path, err.message)
                end
            end
            obj.fig_array = fig_array;

            % don't attempt to fill tab_array_latex or tab_array_display, since the
            % matlab table object can't easily be reconstructed from the exported tex.
        end

        function figs_out = validate_figs(obj, figs_in)
            %VALIDATE_FIGS Return only valid MATLAB figure handles from input
            % Accepts graphics handles, cell arrays of handles, or empty.
            if isempty(figs_in)
                figs_out = gobjects(0);
                return;
            end

            % Unwrap cell arrays
            if iscell(figs_in)
                try
                    figs_in = [figs_in{:}];
                catch
                    figs_out = gobjects(0);
                    return;
                end
            end

            % Flatten
            figs_flat = figs_in(:).';

            % check if figure
            has_type = isprop(figs_flat,'Type');
            is_fig = false(size(figs_flat));
            is_fig(has_type) = strcmp({figs_flat(has_type).Type},'figure');
            valid_mask = ishghandle(figs_flat) &  is_fig;

            figs_flat(~valid_mask) = gobjects(1);

            % assign to output, taking into account if figs_flat is smaller or larger than desired
            figs_out = gobjects(1,length(obj.fig_names));
            len = min(length(figs_flat), length(figs_out));
            figs_out(1:len) = figs_flat(1:len);
        end
    end
end
