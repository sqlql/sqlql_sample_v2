module HauteCouture
  class InvalidQuery < StandardError; end

  ALLOWED_NODES = %i[
    select_stmt res_target column_ref string a_star a_const range_var join_expr
    a_expr bool_expr null_test boolean_test sort_by func_call list sub_link range_subselect
  ].freeze
  AGGREGATES = %w[count min max sum avg].freeze
  OPERATORS = %w[= <> < > <= >= + - * / % ~~ !~~ ~~* !~~*].freeze

  module_function

  def run(query:, user:)
    statement = checked_select(query)
    # Insert the validated statement as a subtree, never as raw SQL in the wrapper.
    wrapper = PgQuery.parse(<<~SQL)
      WITH users AS (#{user.for_haute_couture_sql})
        , comments AS (#{Comment.for_haute_couture(user).to_sql})
        , t AS (SELECT 1)
      SELECT JSON_AGG(t) AS result FROM t
    SQL
    wrapper.tree.stmts.first.stmt.select_stmt.with_clause.ctes.last.common_table_expr.ctequery = statement

    ActiveRecord::Base.connection_pool.with_connection do |connection|
      connection.transaction do
        connection.execute("SET TRANSACTION READ ONLY")
        connection.execute(wrapper.deparse).first["result"] || "[]"
      end
    end
  end

  def checked_select(query)
    raise InvalidQuery unless query.is_a?(String)
    parsed = PgQuery.parse(query)
    statements = parsed.tree.stmts
    raise InvalidQuery unless statements.one? && statements.first.stmt.node == :select_stmt

    parsed.walk! do |node|
      case node
      when PgQuery::Node
        raise InvalidQuery unless ALLOWED_NODES.include?(node.node)
      when PgQuery::SelectStmt
        raise InvalidQuery if node.into_clause || node.with_clause || node.locking_clause.any?
      when PgQuery::RangeVar
        raise InvalidQuery unless node.catalogname.empty? && node.schemaname.empty? &&
          %w[users comments].include?(node.relname)
      when PgQuery::FuncCall
        raise InvalidQuery unless node.funcname.one? && AGGREGATES.include?(node.funcname.first.string.sval)
      when PgQuery::A_Expr
        raise InvalidQuery unless node.name.one? && OPERATORS.include?(node.name.first.string.sval)
      when PgQuery::SubLink
        raise InvalidQuery if node.oper_name.any?
      when PgQuery::SortBy
        raise InvalidQuery if node.use_op.any?
      end
    end
    statements.first.stmt
  end
end
