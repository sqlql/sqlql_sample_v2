class HauteCoutureController < ApplicationController
  before_action :authenticate

  def show
    render json: HauteCouture.run(query: haute_couture_params[:query], user: @user)
  rescue HauteCouture::InvalidQuery, PgQuery::ParseError
    head :bad_request
  end

  private

  def haute_couture_params
    params.require(:haute_couture).permit(:query)
  end
end
