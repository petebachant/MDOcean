% Write each analysis's inputs and outputs where the Calkit pipeline's
% analysis and postpro stages read them (see calkit.yaml)
p = parameters();
b = var_bounds();

analysis_list = get_all_analyses();

for i = 1:length(analysis_list)
    analysis_obj = feval(analysis_list{i}, p, b);
    analysis_obj.write_calkit_lists('dev/calkit');
end
