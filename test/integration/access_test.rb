ENV["RAILS_ENV"] = "test"
require_relative "../../config/environment"
require "rails/test_help"
require "minitest/autorun"

class AccessTest < ActionDispatch::IntegrationTest
  setup do
    @viewer = User.create!(name: "viewer", key: SecureRandom.hex, privacy: true)
    other = User.create!(name: "other", key: SecureRandom.hex)
    User.create!(name: "hidden", key: SecureRandom.hex, privacy: true)
    @own = @viewer.comments.create!(content: "own", privacy: true)
    @public = other.comments.create!(content: "public")
    @private = other.comments.create!(content: "private", privacy: true)
    @headers = { "Authorization" => "Bearer #{@viewer.key}" }
  end

  test "likes require a visible comment" do
    assert_no_difference "Like.count" do
      post "/comments/#{@private.id}/likes", headers: @headers
      assert_response :not_found
    end
  end

  test "public and own private comments can be liked" do
    [ @public, @own ].each do |comment|
      post "/comments/#{comment.id}/likes", headers: @headers
      assert_response :success
      assert @viewer.likes.exists?(comment: comment)
    end
  end

  test "queries return only visible rows and projected user fields" do
    query "SELECT * FROM users ORDER BY id"
    assert_response :success
    rows = response.parsed_body
    assert_equal [ "viewer", "other" ], rows.pluck("name")
    assert rows.none? { |row| row.key?("key") }
    query "SELECT c.content, count(*) AS n FROM comments c JOIN users u ON u.id = c.user_id GROUP BY c.content ORDER BY c.content"
    assert_response :success
    assert_equal [ "own", "public" ], response.parsed_body.pluck("content")
  end

  test "queries cannot read outside the visibility scopes" do
    query "SELECT id FROM public.users"
    assert_response :bad_request
  end

  test "nested queries and empty results also respect the visibility scopes" do
    query "SELECT id FROM users WHERE id IN (SELECT user_id FROM comments) ORDER BY id"
    assert_response :success
    assert_equal [ @viewer.id, @public.user_id ], response.parsed_body.pluck("id")
    query "SELECT id FROM comments WHERE id = #{@private.id}"
    assert_response :success
    assert_equal [], response.parsed_body
  end

  test "rejects unapproved sources, operations and functions before execution" do
    [
      "SELECT * FROM likes",
      "SELECT * FROM (SELECT id FROM public.comments) AS c",
      "SELECT id FROM users UNION SELECT id FROM public.users",
      "SELECT id FROM users; SELECT id FROM comments",
      "UPDATE comments SET content = 'changed' WHERE false",
      "SELECT id INTO copy FROM users",
      "SELECT id FROM users FOR UPDATE",
      "SELECT id FROM users WHERE id = ANY (SELECT user_id FROM comments)",
      "SELECT current_database()",
      "SELECT id::text FROM users",
      "WITH other AS (SELECT 1) SELECT * FROM other"
    ].each do |sql|
      assert_raises(HauteCouture::InvalidQuery, sql) { HauteCouture.checked_select(sql) }
    end
  end

  private

  def query(sql)
    get "/haute_couture", params: { haute_couture: { query: sql } }, headers: @headers
  end
end
