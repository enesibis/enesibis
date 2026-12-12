SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO



/* =====================================================================================
   _FrontProcOrder - GÜVENLİK İNCELEMESİ ÖZETİ
   Düzeltilen SQL injection noktaları (dönen sütunlar ve işlevler değiştirilmedi):
   1. @DBName 44 yerde dinamik SQL'e çıplak ekleniyordu (USE, 3 parçalı ad, EXEC, metin içinde).
      USE / nesne adlarında QUOTENAME'li @DBNameQ, metin içinde kaçışlanmış @DBNameS/@DBNameBareS kullanılıyor.
   2. @PriceBy kolon adı olarak ekleniyordu -> QUOTENAME (@PriceByQ).
   3. @LanguageCode, @CouponCode, @OrderContract, @OrderNote, @StaffOrderNote, @Container, @MarketPlaceCode,
      @PriceInText, @PaymentErrorMsg, @OrderReferenceNo metin olarak ekleniyordu -> tek tırnak kaçışlandı.
      (Orijinalde tırnak içeren normal bir değer, ör. "O'Neil", sorguyu bozuyordu; artık doğru kaydedilir.)
   4. @Quantity (Tran 16, 72) ve @OrderDetailIDList (Tran 225) sayı/liste olarak tırnaksız ekleniyordu -> içerik doğrulaması.
   5. BankGlobalMessages'tan gelen @Response ve @ShippingPriceTitle metinleri kaçışlandı (mesajda ' varsa sipariş SQL'i bozuluyordu).
   NULL davranışı korunur: NULL parametre orijinalde dinamik SQL'i NULL yapıyorsa yine aynı şekilde NULL yapar.

   Düzeltilmeyen / bilgi notları:
   - IDOR: birçok Trantype OrderID/OrderDetailID/InvoiceOrderID'yi müşteriye ait mi diye kontrol etmiyor (ayrıntı her Trantype notunda).
   - Tran 1, 3, 4, 8, 77'de USE yok; prosedürün kendi veritabanında çalışıyorlar.
   - Ön yüklemede DB'den okunan @PaymentRecordType (PaymentMethod.RecordType) sayı gibi tırnaksız ekleniyor (ikinci derece risk, admin verisi).
   - Sabit veritabanı adları: _TestShopproMain, _TestShopproMainAdmin, _ShopProMain, UpworkShopproMainV2a.
   - @ShopproMain = DB_NAME() (sunucu kontrollü), değiştirilmedi.
   - Kullanılmayan parametreler: @FromDate, @InvoiceOrderNo, @CartTypee, @PosRatioPrice, @RegionID, @FilterExpiry, @ParameterCustomerS,
     @UseCurrencyType, @CurrencyPriceType, @ParameterOrder, @CartAdmin, @MaximumOrderQuantity, @ParameterProduct, @DefaultCurrencyID,
     @CustomerGroupIDParam, @TaxInRatio, @CurrencyCart, @CustomerExtraDiscount, @CustomerIncreaseRate, @HasStockVisible.
     (Not: @ParameterOrders yazımı büyük/küçük harf duyarsız olduğu için @ParameterOrderS parametresini kullanır.)
   - Kullanılmayan değişkenler: @SQLsayac, @SQLURUN, @Sql71, @SQL5, @Year; @Dispatch okunuyor ama kullanılmıyor.
   ===================================================================================== */
ALTER PROCEDURE [dbo].[_FrontProcOrder] @DBName SYSNAME
	,@Trantype INT
	,@CustomerID UNIQUEIDENTIFIER
	,@PaymentMethodID INT = NULL
	,@OrderID INT
	,@LanguageCode VARCHAR(3) = NULL
	,@PriceBy NVARCHAR(20) = 'saleprice'
	,@PriceInText NVARCHAR(500) = 0
	,@OrderStatusID INT = 0
	,/* 11 ise teklif */
	@FromDate DATE = NULL
	,@ToDate DATE = NULL
	,@CartID INT = NULL
	,@BonusTable BonusTableType READONLY
	,@BonusAmount DECIMAL(18, 2) = 0
	,@CouponCode NVARCHAR(250) = ''
	,@OrderContract NVARCHAR(max) = ''
	,@CartTime INT = 0
	,@PaymentErrorMsg NVARCHAR(800) = ''
	,@PromotionalDiscount DECIMAL(18, 2) = 0
	,@StartDate DATETIME = NULL
	,@EndDate DATETIME = NULL
	,@DiscountType NVARCHAR(1) = 'P'
	,/* Arabama için yapmıştık eğer üründe kampanya varsa iskonta yapmasın diye */
	@PriceDecimal INT = 2
	,@CartType INT = 0
	,@DiscountTypeInvoice INT = 1
	,/* Eta da kullandı katmanlı iskontomu yoksa direkt iskontamı yapalım @DiscountTypeInvoice=1 olunca katmanlı default olanı */
	@InvoiceOrderID INT = 0
	,@Total DECIMAL(18, 6) = 0
	,@TotalCurrencyID INT = 1
	,@InvoiceOrderNo NVARCHAR(250) = NULL
	,@MarketPlaceCode NVARCHAR(200) = NULL
	,@OrderDetailID INT = 0
	,@Quantity NVARCHAR(250) = NULL
	,@CartTypee INT = 0
	,/* bu alan iptal */
	@UseGift INT = 0
	,@OrderNote NVARCHAR(250) = ''
	,@PosRatioPrice DECIMAL(18, 2) = 0
	,@CouponRatio DECIMAL(18, 6) = 0
	,@DepotID INT = 0
	,@CompanyID INT = NULL
	,@ShippingPrice DECIMAL(18, 6) = 0
	,@ShippingTaxRatio DECIMAL(18, 6) = 0
	,@BillingAddressID INT = 0
	,@DeliveryAddressID INT = 0
	,@ShippingCompanyID INT = 0
	,@UserAccountID UNIQUEIDENTIFIER = '00000000-0000-0000-0000-000000000000'
	,@DeliveryDate DATETIME = '2018-01-01'
	,@PaymentMethodDiscount1 DECIMAL(18, 2) = 0
	,@AlwaysSendUserAccount INT = 0
	,/* keskin için yaptık herzman satış temsilcisi olsun istediler */
	@SendDeliveryAddressIfDifferent INT = 0
	,/* neutron için yaptık aynı teslimat adresini kayıt yapmıyor */
	@DiscountOption INT = 0
	,@RegionID SMALLINT = 0
	,@ProductSQLType SMALLINT = 1
	,@HasPromotion SMALLINT = 0
	,@UpdateExchangePrice BIT = 0
	,@FilterExpiry NVARCHAR(20) = ''
	,@ParameterCustomerS INT = 0
	,@ParameterOrderS BIGINT = 0
	,@UseCurrencyType NVARCHAR(5) = 'true'
	,@CurrencyPriceType NVARCHAR = '1'
	,@Container NVARCHAR(250) = ''
	,@Page INT = 0
	,@ProductID INT = NULL
	,@MemberCode NVARCHAR(150) = NULL
	,@WebSite NVARCHAR(150) = NULL

	,@UnitPrice		DECIMAL(18,8)=NULL
	,@CommissionType nvarchar(5)=null
	,
	/*ParamSQL Parametreleri*/
	@ParameterOrder BIGINT = NULL
	,@ParameterAdmin BIGINT = NULL
	,@CartAdmin INT = NULL
	,@ParameterCustomer INT = NULL
	,@MaximumOrderQuantity INT = NULL
	,@ParameterProduct INT = NULL
	,@DefaultCurrencyID INT = NULL
	,@CustomerGroupIDParam INT = NULL
	,@TaxInRatio INT = 1
	,/* buras ürünleri gösterirken Kdv hariç göster ile ilgilş Procorder da buna gerek yok */
	/*yeni*/
	@HasStockVisible INT = 0
	,@LimitTracing INT = 0
	,@LimitTracingInfo INT = 0
	,@CurrencyCart INT = 1
	,
	/*Company*/
	@ParameterCompany INT = 0
	,@CustomerDiscount1 DECIMAL(18, 2) = 0
	,@CustomerDiscount2 DECIMAL(18, 2) = 0
	,@CustomerDiscount3 DECIMAL(18, 2) = 0
	,@CustomerDiscountID INT = 0
	,@CompanyCurrencyID INT = NULL
	,@ParameterSoftware INT = 0
	,@NoTax BIT = 0
	,@CustomerDiscount DECIMAL(18, 2) = 0
	,@CustomerExtraDiscount DECIMAL(18, 2) = 0
	,@CustomerIncreaseRate DECIMAL(18, 2) = 1
	,@CustomerGroupDiscount DECIMAL(18, 2) = 0
	,@PosManagementRatioID INT = NULL
	,@IsSubDealerOrder INT = NULL
	,@CancelStatusID NVARCHAR(1) = NULL
	/*ParamSQL Parametreleri*/
	,@OrderReferenceNo NVARCHAR(20) = NULL
	,@StaffOrderNote NVARCHAR(500) = NULL
	,@OrderDetailIDList NVARCHAR(500) = NULL
AS
DECLARE @CompanyExtraDiscount DECIMAL(18, 2) = 0
DECLARE @SQL NVARCHAR(MAX) = ''
DECLARE @SQL6 NVARCHAR(MAX) = ''
DECLARE @SQL1 NVARCHAR(MAX) = ''
DECLARE @SQL2 NVARCHAR(MAX) = ''
DECLARE @SQL20 NVARCHAR(MAX) = ''
DECLARE @SQL200 NVARCHAR(MAX) = ''
DECLARE @SQL21 NVARCHAR(MAX) = ''
DECLARE @SQL3 NVARCHAR(MAX) = ''
DECLARE @SQL4 NVARCHAR(MAX) = ''
DECLARE @SQL5 NVARCHAR(MAX) = ''
DECLARE @SQL0 NVARCHAR(MAX) = ''
DECLARE @SQLsayac NVARCHAR(MAX) = ''
DECLARE @SQLURUN NVARCHAR(MAX) = ''
DECLARE @PrintInvoice INT = 0
DECLARE @FlagIsAdminProc INT = 0
DECLARE @BonusDetailsId INT
DECLARE @Out FLOAT
DECLARE @ShopproMain NVARCHAR(100)
DECLARE @CurrencyTokenNumber INT = 0
DECLARE @SubDealer INT=0

/* GÜVENLİK: dinamik SQL'e eklenen kullanıcı girdileri için güvenli karşılıklar.
   @DBNameQ     : USE / 3 parçalı ad için QUOTENAME'li DB adı (baş/son boşluk ve dış köşeli parantez
                  orijinaldeki USE davranışıyla aynı olacak şekilde temizlenir).
   @DBNameS     : DB adının metin (literal) içinde kullanılacak, tek tırnakları kaçışlanmış hali.
   @DBNameBareS : CheckHasStock'a parametre olarak giden çıplak DB adının kaçışlanmış hali.
   @PriceByQ    : Currency.<kolon> için QUOTENAME'li kolon adı.
   @LanguageCodeS: dil kodunun metin içinde kullanılacak kaçışlanmış hali.
   NULL davranışı korunur: girdi NULL ise bunlar da NULL olur ve orijinaldeki gibi dinamik SQL NULL'a döner. */
DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
IF @DBNameBare LIKE N'[[]%]'
	SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare, 2, LEN(@DBNameBare) - 2), N']]', N']')
DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)
DECLARE @DBNameS NVARCHAR(300) = REPLACE(@DBName, N'''', N'''''')
DECLARE @DBNameBareS NVARCHAR(600) = REPLACE(@DBNameBare, N'''', N'''''')
DECLARE @PriceByQ NVARCHAR(50) = QUOTENAME(LTRIM(RTRIM(@PriceBy)))
DECLARE @LanguageCodeS NVARCHAR(10) = REPLACE(CAST(@LanguageCode AS NVARCHAR(10)), N'''', N'''''')

SET @ShopproMain = (
		SELECT db_name()
		)



DECLARE @SQLORDER NVARCHAR(MAX) = ''
DECLARE @SQLORDER2 NVARCHAR(MAX) = ''



SET @DepotID = isnull(@DepotID, 0)
SET @CartType = isnull(@CartType, 0) /* 0 sipariş, 1 teklif */



DECLARE @RowStartIndex INT = 1
DECLARE @RowEndIndex INT = 20
DECLARE @Sql71 NVARCHAR(max) = ''



SET @CustomerDiscountID = isnull(@CustomerDiscountID, 0)
SET @ParameterSoftware = isnull(@ParameterSoftware, 0)
SET @ParameterCompany = isnull(@ParameterCompany, 0)
SET @CustomerDiscount1 = isnull(@CustomerDiscount1, 0)
SET @CustomerDiscount2 = isnull(@CustomerDiscount2, 0)
SET @CustomerDiscount3 = isnull(@CustomerDiscount3, 0)



IF @NoTax IS NULL
	SET @NoTax = 0



/* if @Trantype=1 or @Trantype=17 or @Trantype=12 or @Trantype=77 or @Trantype=6 or @Trantype=14 */
/* BEGIN */
/* V1 */
/* Currency ortak Table'a alındı. Manuel kullananler kendi db de ki currency tablosuna, otomatik kullananlar _TestShopproMain tablosunda ki table'a bakıyor. */
/* declare @Currency nvarchar(max) */
/* set @Currency='' */
/* if @UseCurrencyType='true' */
/* Döviz satıştan alanlar ForexSalePrice Değerini kullanıyor. */
/* if @CurrencyPriceType='2' */
/* set @Currency +='(select CurrencyID,CurrencyToken,ForexSalePrice as SalePrice,DefaultCurrency,CurrencyLocation,ShowCurrency,CurrencyCode,active from _TestShopproMain.dbo.Currency WITH (NOLOCK)) ' */
/* else */
/* set @Currency +='(select CurrencyID,CurrencyToken,SalePrice,DefaultCurrency,CurrencyLocation,ShowCurrency,CurrencyCode,active  from _TestShopproMain.dbo.Currency WITH (NOLOCK)) ' */
/* else */
/* set @Currency +='(select CurrencyID,CurrencyToken,SalePrice,DefaultCurrency,CurrencyLocation,ShowCurrency,CurrencyCode,active from Currency WITH (NOLOCK))  ' */
/* END */
/* if @Trantype=55 */
/* begin */
/* Set @CouponCode=@retval17 */
/* set @CompanyID=@retval19 */
/* set @CustomerID=@retval20 */
/* set @CartType=@retval21 */
/* set @OrderStatusID=@retval22 */
/* set @CartID=@retval23 */
/* set @DepotID=@retval24 */
/* end */
/* TRANTYPE 14 / 17 / 177 / 5 - ÖN YÜKLEME: müşteri/firma parametreleri, iskonto oranları, NoTax, limit ve bakiye,
   ödeme tipi okunur; CheckHasStock ile stok kontrolü yapılır. Tran 14'te ayrıca sepetin ExpiryDate'i güncellenir.
   NOT: @ParameterAdmin NULL gelirse (varsayılan NULL) @ParamSql tümüyle NULL olur ve bu blok sessizce hiçbir şey okumaz
        (limit/stok kontrolleri atlanır). Mevcut davranış korunmuştur.
   NOT (gereksiz): @ParamSql3 ile okunan @Dispatch hiçbir yerde kullanılmıyor; bu sorgu boşuna çalışıyor.
   NOT (gereksiz): @Year değişkeni hiç kullanılmıyor.
   NOT: Trantype 177 için ayrı bir dal yok; sadece bu ön yükleme çalışır ve sonuç dönmez.
   NOT: "@LimitTracing = 1 OR @LimitTracingInfo = 1 AND @CompanyID <> 0" ifadesinde AND önce değerlendirilir;
        @LimitTracing = 1 iken CompanyID kontrolü devre dışı kalır. Davranış korunmuştur. */
IF @Trantype = 14
	OR @Trantype = 17
	OR @Trantype = 177
	OR @Trantype = 5
BEGIN
	DECLARE @Year NVARCHAR(5) = '2020'



	SET @Year = isnull(@Year, YEAR(getdate()))



	DECLARE @ParamSql AS NVARCHAR(max)
	DECLARE @ParamSql3 AS NVARCHAR(max)
	/*dispatch verisini dışarıya alıyor*/
	DECLARE @Dispatch NVARCHAR(5)
	DECLARE @DispatchRetval NVARCHAR(5)



	SET @ParamSql3 = ' USE ' + @DBNameQ + '
				select @Dispatch=case when  (SELECT isnull(Dispatch,'''') FROM Company (NOLOCK)  WHERE companyID=' + cast(@CompanyID AS NVARCHAR(25)) + ') ='''' then 0 else 1 end
			'



	EXEC sp_executesql @ParamSql3
		,N'@Dispatch int  OUTPUT'
		,@Dispatch = @DispatchRetval OUTPUT



	SET @Dispatch = isnull(@DispatchRetval, 0);



	SELECT @ParamSql = ' USE ' + @DBNameQ + 
		';

			declare @HasStockVisible nvarchar(20)
			declare @MultiYear int=1
	
			
			

				select @Limit=cast(isnull(AccountLimit,0) as decimal(18,2)),@CreditLimit=cast(isnull(CreditLimit,0) as decimal(18,2)),@TransferLimit=cast(isnull(TransferLimit,0) as decimal(18,2)),@CurrentLimit=cast(isnull(CurrentLimit,0) as decimal(18,2)),
				@NoTax=Cast(IIF(ISNULL(CustomerGroup.NoTax,0)=1 OR ISNULL(Company.NoTax,0)=1,1,0) as bit) ,@ParameterSoftware=ISNULL(Company.ParameterSoftware,0),@ParameterCompany=ISNULL(ParameterCompany,0),
				
					/* 
	
	
			Bu bölüm iptal edildi
			@CustomerDiscount=CAST( (1-(1 - (CAST(iif(Customer.CustomerRole=1 and isnull(Customer.ExtraDiscount,0)>0,isnull(Customer.ExtraDiscount,0),isnull(Company.Discount,0)) AS DECIMAL(18, 2)) / 100)) * (1 + (CAST(ISNULL(Customer.IncreaseRate, 0) AS DECIMAL(18, 2)) / 100)) * (1 + (ISNULL(Customer.ExtraIncreaseRate, 0)  / 100)))*100 AS DECIMAL(18, 2))

			Burası alt bayi için liste fiyatı üzerinden fiyat indirimi veya artırımı
	
	
			*/
			@CustomerDiscount=  isnull(Company.Discount,0),
			@ExtraIncreaseRate=  iif(isnull(Company.ExtraIncreaseRate,0)=0,1,1+Cast(Company.ExtraIncreaseRate/100 AS DECIMAL(18, 2))),
	

				
				@CompanyExtraDiscount=Company.ExtraDiscount, @CustomerDiscount1=Company.CustomerDiscount1,@CustomerDiscount2=Company.CustomerDiscount2,@CustomerDiscount3=iif(company.ParameterCompany&power(2,9)=power(2,9),0,isnull(Company.CustomerDiscount3,0)),@CustomerDiscountID=Company.CustomerDiscountID,@ParameterCustomer=Customer.ParameterCustomer,@ParameterCustomerGroup=Customer.ParameterCustomerGroup,@CompanyCurrencyID=Company.CompanyCurrencyID, @CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0), @CustomerGroupID=customer.CustomerGroupID,@CompanyActive = ISNULL(Company.Active, ''1'')
	from customer (NOLOCK) Left join Company (NOLOCK) on Company.CompanyID=Customer.CompanyID
	inner join CustomerGroup (NOLOCK) on customer.CustomerGroupID=CustomerGroup.CustomerGroupID
	where Customer.CustomerID = ''' 
		+ CAST(@CustomerID AS NVARCHAR(50)) + '''
			 '

/*stok sorgularken expirydate kontrolu*/
	begin
		SELECT @ParamSql += ' 
			EXEC _ShopProMain.dbo.CheckHasStock
			@DBName = N''' + @DBNameBareS + ''',
			@CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''',
			@CompanyID = ' + cast(@CompanyID AS NVARCHAR(25)) + ',
			@ParameterAdmin = ' + cast(@ParameterAdmin AS NVARCHAR(25)) + ',
			@HasStock = @HasStock OUTPUT
			select @HasStock=@HasStock
	
	'
	end


	IF @LimitTracing = 1
		OR @LimitTracingInfo = 1
		AND @CompanyID <> 0
	BEGIN
		SET @ParamSql += '
			
		
		/*Kapanmamış siparişlerin toplamı*/
		Declare @TotalPendingOrders nvarchar(250)
		Declare @TaxOfTotalPendingOrders nvarchar(250)


		set @TaxOfTotalPendingOrders=(select 1+avg(OrderDetail.TaxRatio)/100
		FROM orderdetail (NOLOCK)
		INNER JOIN [Order] (NOLOCK)
		ON [Order].ID = OrderDetail.OrderID
		WHERE [Order].CompanyID = ' + cast(@CompanyID AS NVARCHAR(25)) + 
			')
		set @TotalPendingOrders=isnull((SELECT
		ISNULL(SUM(CAST(((Price)*orderdetail.exchangeprice * (Quantity - ISNULL(QuantityDelivered, 0))) * (1 - iif(ISNULL(OrderDetail.Discount1, 0) = 0, 0, ISNULL(OrderDetail.Discount1, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount2, 0) = 0, 0, ISNULL(OrderDetail.Discount2, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount3, 0) = 0, 0, ISNULL(OrderDetail.Discount3, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount4, 0) = 0, 0, ISNULL(OrderDetail.Discount4, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount5, 0) = 0, 0, ISNULL(OrderDetail.Discount5, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount6, 0) = 0, 0, ISNULL(OrderDetail.Discount6, 0)) / 100) * (1 - iif(ISNULL([Order].Discount1, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))) / 100) * (1 - iif(ISNULL([Order].Discount2, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))) / 100) * (1 - iif(ISNULL([Order].Discount3, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))) / 100) * (1 - iif(ISNULL([Order].Discount4, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))) / 100) * (1 - iif(ISNULL([Order].Discount5, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))) / 100)*(1+(OrderDetail.TaxRatio/100)) AS decimal(18, 2))),0)
		FROM orderdetail (NOLOCK)
		INNER JOIN [Order] (NOLOCK)
		ON [Order].ID = OrderDetail.OrderID
		WHERE ((orderdetail.Quantity - isnull(QuantityDelivered,0) != 0 and orderstatusID  = 2 )  or [order].OrderStatusID in (1,3,4,6) )  AND [Order].CompanyID = ' 
			+ cast(@CompanyID AS NVARCHAR(25)) + ' and [OrderDetail].[close]=0),0) 
			
			  '
			/* yukarida sorgu dealeraccountactivityde oldugu gibi değiştirildi  
			  [Order].OrderStatusID in (1,3,4,6)  yerine alttdaki yazıldı
			  orderdetail.Quantity-QuantityDelivered !=0 
			  
			  
			  */
	END



	/* SET @ParamSql+=' */
	/* if @LimitTracing=1 or @LimitTracingInfo=1 */
	/* begin */
	/* select @TotalPendingOrdersLimit=sum(Total) */
	/* FROM [Order] */
	/* WHERE [Order].CompanyID = '+cast(@CompanyID as nvarchar(25))+' and [order].OrderStatusID in (1,2,3,4) */
	/* end */
	/* ' */
	SET @ParamSql += '
			  Select @PaymentRecordType=RecordType,@PaymentMethodDiscount1=Discount1 from PaymentMethod (NOLOCK) where ID=' + cast(isnull(@PaymentMethodID, 1) AS NVARCHAR(25))



	IF @LimitTracing = 1
		OR @LimitTracingInfo = 1
		AND @CompanyID <> 0
	BEGIN
		SET @ParamSql += '

IF (
		EXISTS (
			SELECT name
			FROM master.dbo.sysdatabases
			WHERE name = ''UpworkShopproMainV2a''
			)
		)
	IF EXISTS (
			SELECT TOP 1 MemberParameter.MultiYear
			FROM UpworkShopproMainV2a.dbo.MemberParameter (NOLOCK)
			INNER JOIN UpworkShopproMainV2a.dbo.Member (NOLOCK) ON Member.ID = MemberParameter.MemberID
			WHERE Member.ServiceDBName = ''' + @DBNameS + '''
				AND MultiYear = 1
			)
	BEGIN
		SET @MultiYear = 1
	END
	ELSE
	BEGIN
		IF EXISTS (
				SELECT TOP 1 MemberParameter.MultiYear
				FROM UpworkShopproMainV2a.dbo.MemberParameter (NOLOCK)
				INNER JOIN UpworkShopproMainV2a.dbo.Member ON Member.ID = MemberParameter.MemberID
				WHERE Member.ServiceDBName = ''' + @DBNameS + '''
					AND isnull(MultiYear, 0) = 0
				)
		BEGIN
			SET @MultiYear = 0
		END
	END


		

			  

		
			  '
		SET @ParamSql += '
		
			BEGIN
				SELECT @Balance = SUM(DealerAccountActivity.Borc) - SUM(DealerAccountActivity.Alacak)
				FROM DealerAccountActivity (NOLOCK)
				INNER JOIN Company (NOLOCK) ON Company.CompanyID = DealerAccountActivity.CompanyID
				INNER JOIN Currency (NOLOCK) ON Currency.CurrencyID = DealerAccountActivity.CurrencyID
				WHERE DealerAccountActivity.CompanyID = ' + cast(@CompanyID AS NVARCHAR(25)) + '
					AND DealerAccountActivity.Deleted = 0
					AND (
						year(DealerAccountActivity.CreateDate) = YEAR(getdate())
						OR @MultiYear = 1
						)
				GROUP BY Company.AccountLimit
					,Company.CheckRisk
					,Company.Dispatch
					,Company.WayBillTotal
					,Currency.CurrencyToken
					,Company.Field1
			END

			'
	END



	IF @ParameterOrders & POWER(2, 23) = POWER(2, 23)
		AND (
			@LimitTracing = 1
			OR @LimitTracingInfo = 1
			)
		SET @ParamSql += ' 
			 
			  select @Balance=@Limit-isnull(@Balance,0)-isnull(@TotalPendingOrders,0)
			  select @CreditLimit=isnull(@CreditLimit,0)
			  select @TransferLimit=isnull(@TransferLimit,0)
			  select @CurrentLimit=isnull(@CurrentLimit,0)
			
			  '
	ELSE IF @LimitTracing = 1
		OR @LimitTracingInfo = 1
		SET @ParamSql += '
			  
			begin
			select @Balance=@Limit-isnull(@Balance,0)
			end
			'
	/* b2bsaygılı için yapıldı vadeli fiyat olarak sepete ürün attıysa discount.discount6 oran geliyor*/
	SET @ParamSql += 'select top 1 @PaymentType=PaymentType from Cartdetail (NOLOCK) where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(max)) + ''' '

	if(@Trantype=14)
	begin
		SET @ParamSql += 
		'
		Update CartDetail
		set ExpiryDate=getdate()
		where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
		'
	end

	DECLARE @ExtraIncreaseRate DECIMAL(18, 2)
	DECLARE @HasStock NVARCHAR(250)
		,@ParameterCustomerGroup INT
		,@CustomerGroupID INT
		,@retval1 INT
		,@retval2 INT
		,@Retval3 INT
		,@Retval4 INT
		,@Retval5 INT
		,@Retval6 DECIMAL(18, 2)
		,@Retval7 DECIMAL(18, 2)
		,@Retval8 DECIMAL(18, 2)
		,@Retval9 DECIMAL(18, 2)
		,@Retval10 DECIMAL(18, 2)
		,@retval11 INT
		,@Retval12 DECIMAL(18, 6)
		,@Retval13 DECIMAL(18, 6)
		,@Retval14 DECIMAL(18, 6)
		,@Retval17 DECIMAL(18, 2)
		,@retval30 INT
		,@Retval40 NVARCHAR(250)
		,@retval41 INT
		,@Retval42 DECIMAL(18, 2)
		,@Retval43 DECIMAL(18, 2)
		,@Retval44 DECIMAL(18, 2)
		,@Retval45 DECIMAL(18, 2)
		,@Retval46 DECIMAL(18, 2)
		,@Retval47 DECIMAL(18, 2)
		,@PaymentType INT
		,@CurrentLimit DECIMAL(18, 6)
		,@TransferLimit DECIMAL(18, 6)
		,@CreditLimit DECIMAL(18, 6)
		,@PaymentRecordType NVARCHAR(250)
		,@Limit DECIMAL(18, 6)
		,@Balance DECIMAL(18, 6)
		,@CompanyActive CHAR(1)


	EXEC sp_executesql @ParamSql
		,N'
	
@ParameterCustomer int  OUTPUT,
@ParameterCompany int  OUTPUT,
@ParameterSoftware int  OUTPUT,
@CustomerDiscountID int  OUTPUT,
@ParameterCustomerGroup int  OUTPUT,
@CustomerDiscount decimal(18,2)  OUTPUT,
@CompanyExtraDiscount  decimal(18,2)  OUTPUT,
@CustomerDiscount1  decimal(18,2)  OUTPUT,
@CustomerDiscount2  decimal(18,2)  OUTPUT,
@CustomerDiscount3  decimal(18,2)  OUTPUT,
@CompanyCurrencyID int OUTPUT,
@CustomerGroupID  int  OUTPUT,
@NoTax int OUTPUT,
@CustomerGroupDiscount  decimal(18,2)  OUTPUT,
@ExtraIncreaseRate decimal(18,2)  OUTPUT,



@PaymentType int OUTPUT,

@HasStock nvarchar(250)  OUTPUT,
@PaymentRecordType nvarchar(250) OUTPUT,
@Balance decimal(18,6) OUTPUT,
@Limit decimal(18,6) OUTPUT,
@CreditLimit decimal(18,6) OUTPUT,
@TransferLimit decimal(18,6) OUTPUT,
@CurrentLimit decimal(18,6) OUTPUT,
@PaymentMethodDiscount1  decimal(18,2)  OUTPUT,
@CompanyActive CHAR(1) OUTPUT

	'
		,@ParameterCustomer = @retval1 OUTPUT
		,@ParameterCompany = @retval2 OUTPUT
		,@ParameterSoftware = @retval3 OUTPUT
		,@CustomerDiscountID = @retval4 OUTPUT
		,@ParameterCustomerGroup = @retval5 OUTPUT
		,@CustomerDiscount = @retval6 OUTPUT
		,@CompanyExtraDiscount = @retval7 OUTPUT
		,@CustomerDiscount1 = @retval8 OUTPUT
		,@CustomerDiscount2 = @retval9 OUTPUT
		,@CustomerDiscount3 = @retval10 OUTPUT
		,@CompanyCurrencyID = @Retval11 OUTPUT
		,@CustomerGroupID = @Retval12 OUTPUT
		,@NoTax = @retval13 OUTPUT
		,@CustomerGroupDiscount = @retval14 OUTPUT
		,@ExtraIncreaseRate = @Retval17 OUTPUT
		,@PaymentType = @retval30 OUTPUT
		,@HasStock = @retval40 OUTPUT
		,@PaymentRecordType = @Retval41 OUTPUT
		,@Balance = @retval42 OUTPUT
		,@Limit = @Retval43 OUTPUT
		,@CreditLimit = @Retval44 OUTPUT
		,@TransferLimit = @Retval45 OUTPUT
		,@CurrentLimit = @Retval46 OUTPUT
		,@PaymentMethodDiscount1 = @retval47 OUTPUT
		,@CompanyActive = @CompanyActive OUTPUT;



	SET @ParameterCustomer = isnull(@retval1, 0);
	SET @ParameterCompany = isnull(@retval2, 0);
	SET @ParameterSoftware = isnull(@retval3, 0);
	SET @CustomerDiscountID = isnull(@retval4, 0);
	SET @ParameterCustomerGroup = isnull(@retval5, 0);
	SET @CustomerDiscount = isnull(@retval6, 0)
	SET @CompanyExtraDiscount = isnull(@retval7, 0)
	SET @CustomerDiscount1 = isnull(@retval8, 0)
	SET @CustomerDiscount2 = isnull(@retval9, 0)
	SET @CustomerDiscount3 = isnull(@retval10, 0)
	SET @CompanyCurrencyID = isnull(@Retval11, 1)
	SET @CustomerGroupID = isnull(@Retval12, 1)
	SET @NoTax = isnull(@retval13, 0)
	SET @CustomerGroupDiscount = ISNULL(@retval14, 0)
	SET @ExtraIncreaseRate = isnull(@retval17, 1)
	SET @PaymentType = isnull(@retval30, 0)
	SET @HasStock = isnull(@retval40, 0);
	SET @PaymentRecordType = isnull(@Retval41, 0);
	SET @Balance = isnull(@retval42, 0);
	/*	SET @Limit = ISNULL(@Limit, 0); bu sekildeydi ferit degistirdi alttaki yapti neden boyle olmus anlamadik*/
	SET @Limit = ISNULL(@retval43, 0);
	SET @CreditLimit = ISNULL(@Retval44, 0);
	SET @TransferLimit = ISNULL(@Retval45, 0);
	SET @CurrentLimit = ISNULL(@Retval46, 0);
	SET @PaymentMethodDiscount1 = isnull(@retval47, 0)
		/* ======================================================= */
END



/* TRANTYPE 14 - Firma pasifse 'CompanyNotActive' mesajı ile ResponseCode=2 döner. */
  IF @Trantype = 14 AND ISNULL(@CompanyActive, '1') <> '1'
  BEGIN
      SELECT 2 AS ResponseCode
           , Description AS Response
      FROM _TestShopproMain.dbo.BankGlobalMessages (NOLOCK)
      WHERE Code = 'CompanyNotActive'
        AND LanguageCode = ISNULL(@LanguageCode, 'TR')
      RETURN
  END

/*b2bEurobump için özel yazıldı*/
/* TRANTYPE 14 - SİPARİŞ ÖNCESİ KONTROL: stok, cari limit (AccountLimit), kredi kartı/havale/açık hesap limitleri kontrol edilir.
   LimitTracing=1 ise limit aşımında ResponseCode=2 dönülür ve sipariş oluşturulmaz.
   Sonra ProductSQLType=4 veya DB 'b2bSgs' ise Trantype 140'a geçilir (sipariş burada oluşturulur);
   aksi halde Tran 14 hiçbir sonuç dönmez.
   NOT (gereksiz): PRINT 'sergen' hata ayıklama satırıdır, sonuç kümesini etkilemez. */
IF @Trantype = 14
BEGIN
	DECLARE @ResponseCode INT = 0
	DECLARE @Response NVARCHAR(500) = ''



	/* select @Limit as Limit,@CreditLimit as CreditLimit,@TransferLimit as TransferLimit,@CurrentLimit as CurrentLimit, @Total as Total */
	IF ISNULL(@Hasstock, '') <> '0'
	BEGIN
		SELECT 2 AS ResponseCode
			,Description + '' + @HasStock AS Response
		FROM _TestShopproMain.dbo.BankGlobalMessages(NOLOCK)
		WHERE (Code = 'HasStock')
			AND (LanguageCode = 'TR')



		RETURN
	END



	/* select @Limit as Limit,@CreditLimit as CreditLimit,@TransferLimit as TransferLimit,@CurrentLimit as CurrentLimit,@Total as Total,@PaymentMethodCode as PaymentMethodCode */
	IF isnull(@Limit,-1) > 0
		AND @PaymentRecordType = '1'
		AND @Balance IS NOT NULL
	BEGIN
		IF cast(@Balance AS DECIMAL(18, 6)) <= cast(@Total AS DECIMAL(18, 6))
		BEGIN
			IF @LimitTracingInfo = 1
				OR @LimitTracing = 1
				SET @ResponseCode = 1



			SELECT @Response = Description
			FROM _TestShopproMain.dbo.BankGlobalMessages(NOLOCK)
			WHERE (Code = 'AccountLimit')
				AND (LanguageCode = CAST(@LanguageCode AS NVARCHAR(25)))



			/* responsecode=0 sipariş başarılı
responcecode=1 sipariş alındı ama cari limit hatası dönecek. 
responcecode=2 sipariş cari limit hatası
resonsecode 0 ve 2 de tableda ki diğer değerleri okuyacak.
*/
			IF @LimitTracing = 1
			BEGIN
				SET @ResponseCode = 2



				SELECT @ResponseCode AS ResponseCode
					,@Response AS Response



				RETURN
			END
		END
	END



	IF @CreditLimit > 0
		AND @PaymentRecordType = '1'
	BEGIN
		IF cast(@CreditLimit AS DECIMAL(18, 6)) <= cast(@Total AS DECIMAL(18, 6))
		BEGIN
			IF @LimitTracingInfo = 1
				OR @LimitTracing = 1
				SET @ResponseCode = 1



			SELECT @Response = Description
			FROM _TestShopproMain.dbo.BankGlobalMessages(NOLOCK)
			WHERE (Code = 'AccountLimit1')
				AND (LanguageCode = CAST(@LanguageCode AS NVARCHAR(25)))



			/* responsecode=0 sipariş başarılı
			responcecode=1 sipariş alındı ama cari limit hatası dönecek. 
			responcecode=2 sipariş cari limit hatası
			resonsecode 0 ve 2 de tableda ki diğer değerleri okuyacak.
			*/
			IF @LimitTracing = 1
			BEGIN
				PRINT 'sergen'



				SET @ResponseCode = 2



				SELECT @ResponseCode AS ResponseCode
					,@Response AS Response



				RETURN
			END
		END
	END
	ELSE IF @TransferLimit > 0
		AND @PaymentRecordType = '2'
	BEGIN
		IF cast(@TransferLimit AS DECIMAL(18, 6)) <= cast(@Total AS DECIMAL(18, 6))
		BEGIN
			IF @LimitTracingInfo = 1
				OR @LimitTracing = 1
				SET @ResponseCode = 1



			SELECT @Response = Description
			FROM _TestShopproMain.dbo.BankGlobalMessages(NOLOCK)
			WHERE (Code = 'AccountLimit2')
				AND (LanguageCode = CAST(@LanguageCode AS NVARCHAR(25)))



			/* responsecode=0 sipariş başarılı
			responcecode=1 sipariş alındı ama cari limit hatası dönecek. 
			responcecode=2 sipariş cari limit hatası
			resonsecode 0 ve 2 de tableda ki diğer değerleri okuyacak.
			*/
			IF @LimitTracing = 1
			BEGIN
				SET @ResponseCode = 2



				SELECT @ResponseCode AS ResponseCode
					,@Response AS Response



				RETURN
			END
		END
	END
	ELSE IF @CurrentLimit > 0
		AND @PaymentRecordType = '3'
	BEGIN
		IF cast(@CurrentLimit AS DECIMAL(18, 6)) <= cast(@Total AS DECIMAL(18, 6))
		BEGIN
			IF @LimitTracingInfo = 1
				OR @LimitTracing = 1
				SET @ResponseCode = 1



			SELECT @Response = Description
			FROM _TestShopproMain.dbo.BankGlobalMessages(NOLOCK)
			WHERE (Code = 'AccountLimit3')
				AND (LanguageCode = CAST(@LanguageCode AS NVARCHAR(25)))



			/* responsecode=0 sipariş başarılı
			responcecode=1 sipariş alındı ama cari limit hatası dönecek. 
			responcecode=2 sipariş cari limit hatası
			resonsecode 0 ve 2 de tableda ki diğer değerleri okuyacak.
			*/
			IF @LimitTracing = 1
			BEGIN
				SET @ResponseCode = 2



				SELECT @ResponseCode AS ResponseCode
					,@Response AS Response



				RETURN
			END
		END
	END



	IF @ProductSQLType = 4
		SET @Trantype = 140



	IF @DBName = 'b2bSgs'
	BEGIN
		SET @Trantype = 140
		SET @ProductSQLType = 1
	END
			/* else if @DBName='b2bNeutron' */
			/* Begin */
			/* SET @Trantype=14 */
			/* SET @ProductSQLType=1 */
			/* End */
END



/* TRANTYPE 140 - SEPETTEN SİPARİŞ OLUŞTURMA: OrderReferenceNo üretilir (Parameter tablosu kilitlenerek),
   [Order] başlığı, sepetten OrderDetail satırları (fiyat + 15 iskonto), kargo (-2), vade farkı (-1), promosyon ve kupon (-3) satırları eklenir,
   teklifse sepet silinir; Total yeniden hesaplanır.
   Sonuç: ResponseCode, Response, OrderID, CouponValue, CouponChangeID, BonusAmount, OrderReferenceNo.
   NOT: 140 doğrudan çağrılırsa @Response/@ResponseCode tanımlı ama NULL kalır; @PaymentMethodID NULL ise de
        dinamik SQL tümüyle NULL olur ve hiçbir şey çalışmaz. Pratikte 140 yalnızca Tran 14 üzerinden çalışır. Davranış korunmuştur.
   NOT: @SQL20 bu dalda hiç doldurulmuyor (boş); "@Don < 15 AND @Don < 8 / ELSE IF @Don < 15" kolları aynı işi yapıyor.
   NOT: OrderID dolu gelirse "update [order] set [close]=1" çağıranın sahipliği kontrol edilmeden yapılır (IDOR). */
IF @Trantype = 140
BEGIN
	DECLARE @DiscountOptionString NVARCHAR(max)
	DECLARE @DiscountOptionString13 NVARCHAR(600) /* Discount 13 için ayrı yaptım */



	/* if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' */
	/* set @DiscountOptionString+= ' and (isnull(CompanyBrand.ParameterID,0)&1<>1 and isnull(@ParameterCompany,0)&1<>1) ' - False yaprak ürün kampyalar pasif oluyor */
	SET @DiscountOptionString = ' '
	SET @DiscountOptionString13 = ''



	IF @ParameterAdmin & power(2, 29) = POWER(2, 29)
	BEGIN
		SET @DiscountOptionString = '  isnull(CompanyBrandProduct.ParameterID,0)&1<>1 or  ' /* False yaprak ürün bazındaki kampyalar pasif oluyor */
	END



	/* Sabit Fiyat indirimi kullanma */
	/* Ürün kartında Sabit fiyat, indirim oranı ve diğer indirimler aktif olsun*/
	IF ISNULL(@CompanyExtraDiscount, 0) > 0 /* alt bay ise discount12 hariç diğerleri sıfır olsun*/
		SET @DiscountOptionString = ' 1=1 '
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 0
	BEGIN
		SET @DiscountOptionString = '   ((ISNULL(Price.PriceValue,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or (ISNULL(Price.PriceRatio,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or  isnull(Price.CompanyID,0)>0)  '
		SET @DiscountOptionString13 = ' not '
	END
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 1
	BEGIN
		SET @DiscountOptionString = ' 1<>1  '
	END
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 2
		AND @ParameterSoftware <> 0
	BEGIN
		SET @DiscountOptionString = 'isnull(Discount.Discount1,0)=0  '
		SET @DiscountOptionString13 = 'not ' /* ferit ekledi discountoption  2 olduğunda ve çapraz iskonto 0dan büyük olduğunda fiyat indirimini 0 yapması için (ahi ottoman için) */
	END
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 3 /* Y3k Price Ratio indirimlerinde diğer iskontolarda çalışsın istiyor.*/
	BEGIN
		SET @DiscountOptionString = ' isnull(Price.PriceRatio,0)=0   '
	END
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 4 /* Aksay pricevalue ve  Price Ratio aynı anda girilince Privavalue, sadece priceRatio girilince PriceRatio çalışsın..*/
	BEGIN
		SET @DiscountOptionString = ' ISNULL(Price.PriceValue, 0) > 0   '
	END
	ELSE
		SET @DiscountOptionString = ' 1=1 '



	IF @ParameterCompany & 1 = 1
	BEGIN
		SET @DiscountOptionString = ' 1=1'
		SET @DiscountOptionString13 = '' /* Kampanya İndirminden Yararlanmasın */
	END



	SET @DiscountOptionString += ' or (ISNULL(CartDetail.PriceValue,0)>0 or 1<>1) '



	SELECT @SQLORDER = '
	use ' + @DBNameQ



	SELECT @SQLORDER += '
	

	DECLARE @UserAccountID UNIQUEIDENTIFIER
	DECLARE @OrderStatusID int= '



IF @OrderStatusID <> 11
BEGIN
	IF @DBName = 'sgsanayedek'
	BEGIN

			DECLARE @SubDealerSQL AS NVARCHAR(max) =''



			SET @SubDealerSQL = 'USE ' + @DBNameQ + ';
		
	SELECT @SubDealer=ParrentCompanyID
		
	FROM Company
	WHERE isnull(ParrentCompanyID, 0) <> 0
	AND CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(max)) + '''

		';


			DECLARE @SubDealerValue INT;

			EXEC sp_executesql @SubDealerSQL
				,N'@SubDealer INT OUTPUT'
				,@SubDealer = @SubDealerValue OUTPUT;



			SET @SubDealer = @SubDealerValue;

			

		IF ISNULL(@SubDealer, 0) > 0
		BEGIN

			SELECT @SQLORDER += ' 22'
		END
	END
	ELSE
	BEGIN
		SELECT @SQLORDER += ' 1'
	END
END
ELSE
BEGIN
	SELECT @SQLORDER += ' 11'
END

	SELECT @SQLORDER += '
	DECLARE @Code nvarchar(12)
	DECLARE @CouponCode NVARCHAR(250)=''' + isnull(REPLACE(CAST(@CouponCode AS NVARCHAR(250)), '''', ''''''), '') + ''''



	IF CAST(@TotalCurrencyID AS NVARCHAR(1)) = '0'
		SET @TotalCurrencyID = 1
	SET @SQLORDER += ' SET @UserAccountID= ''' + CAST(@UserAccountID AS NVARCHAR(max)) + ''''



	IF @AlwaysSendUserAccount = 1
		AND @UserAccountID = '00000000-0000-0000-0000-000000000000'
		SET @SQLORDER += ' SELECT TOP 1 @UserAccountID=UserAccountID from customeruseraccount (NOLOCK) where CompanyID=''' + CAST(@CompanyID AS NVARCHAR(max)) + ''''



	SELECT @SQLORDER += '
		DECLARE @tempNum int
		BEGIN TRANSACTION
		SET @tempNum = CONVERT(INT, replace(isnull((SELECT OrderReferenceNo from Parameter WITH (TABLOCK, HOLDLOCK)),0),''ESP'','''') ) + 1
		SET @Code = ''ESP''+RIGHT(''000000''+ cast(@tempNum as nvarchar), 7)
		Update Parameter SET OrderReferenceNo=@Code
		if @@ROWCOUNT=0 
		insert into Parameter ( OrderReferenceNo)values(@Code)
		COMMIT TRANSACTION

		
		declare @Saleprice float=1
		declare @CompanyCurrencyID int=1

		declare @CurrencyIDOrder int=NUll
		declare @ExchangePriceOrder float=NUll
		
		DECLARE @CompanyExtraDiscount float=0
		

		DECLARE @NoTax bit=0
		DECLARE @CustomerGroupDiscount float=0
		DECLARE @CustomerGroupID int=0
		DECLARE @LASTID INT ,@CouponValue decimal(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')=0,@CouponChangeID int=0,@CouponValueTaxOut decimal(18,6)'



	/* Kemmarket için yapıldı. Teklifte güncelleme yapıldığında yeni bir teklif oluşturuyor. Eski teklif close yapılarak gösterilmiyor. */
	IF @OrderID IS NOT NULL
	BEGIN
		SELECT @SQLORDER += ' 
			update [order] set [close]=1 where ID=' + cast(@OrderID AS NVARCHAR(50)) + '
			'
	END



	SELECT @SQLORDER += '	IF NOT EXISTS(SELECT * FROM CartDetail (NOLOCK) WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	IF (ISNULL(@CartTime, 0) = 1)
		SET @SQLORDER += ' AND DATEADD(MINUTE,5,CartDetail.ExpiryDate)> GETDATE() '



	SELECT @SQLORDER += ')
		update CustomerAddress SET IsDefault=1 from CustomerAddress (NOLOCK) inner join
		Cart (NOLOCK) ON CustomerAddress.CustomerAddressID=Cart.DeliveryAddressID
		 WHERE Cart.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	SET @SQLORDER += ' 
		DECLARE @DeliveryAddressAddressCode nvarchar(300)=''''
		DECLARE @DeliveryAddressAppRowID	 nvarchar(300)=''''
		DECLARE @BillingAddressAppRowID	 nvarchar(300)=''''

		DECLARE @DeliveryAddressFirstName	 nvarchar(300)=''''
		DECLARE @DeliveryAddressLastName	 nvarchar(300)=''''
		DECLARE @DeliveryAddressCompanyName	 nvarchar(300)=''''
		DECLARE @DeliveryAddress			 nvarchar(800)=''''
		DECLARE @DeliveryCountryID			 int=0
		DECLARE @DeliveryCityID				 int=0
		DECLARE @DeliveryCountyID			 int=0
		DECLARE @DeliveryAddressDistrictID	 int=0
		DECLARE @DeliveryAddressPhoneNumber	 nvarchar(300)=''''
		DECLARE @DeliveryAddressID int=0 '
	SET @SQLORDER += ' 
		SET @DeliveryAddressID=' + CAST(@DeliveryAddressID AS NVARCHAR(50)) + '
		DECLARE @BillingAddressTaxOffice nvarchar(300)=''''
		DECLARE @BillingAddressTaxNo nvarchar(300)=''''
		DECLARE @BillingAddressBillingName nvarchar(800)=''''
		DECLARE @BillingAddress			 nvarchar(800)=''''
		DECLARE @BillingCountryID			 int=0
		DECLARE @BillingCityID				 int=0
		DECLARE @BillingCountyID			 int=0
		DECLARE @BillingAddressDistrictID	 int=0
		DECLARE @BillingAddressID			 int=0
		DECLARE @SendDeliveryAddressIfDifferent int=0
		SET @SendDeliveryAddressIfDifferent=' + CAST(isnull(@SendDeliveryAddressIfDifferent, 0) AS NVARCHAR(50))



	IF CAST(@BillingAddressID AS NVARCHAR(50)) <> 0
		SELECT @SQLORDER += '
		SELECT TOP 1 @BillingAddressAppRowID=AppRowID,@BillingAddressTaxOffice=TaxOffice,@BillingAddressID=CustomerAddressID,@BillingAddressTaxNo=TaxNo,@BillingAddressBillingName=BillingAddress.BillingName ,	@BillingAddress=BillingAddress.Address, @BillingCountryID=BillingAddress.CountryID ,@BillingCityID=BillingAddress.CityID, @BillingCountyID=BillingAddress.CountyID
		from CustomerAddress as BillingAddress (NOLOCK) where CustomerAddressID = ' + CAST(@BillingAddressID AS NVARCHAR(50)) + ''
	ELSE
	BEGIN
		SELECT @SQLORDER += '
		SELECT TOP 1  @BillingAddressAppRowID=AppRowID,@BillingAddressID=CustomerAddressID,@BillingAddressTaxOffice=TaxOffice,@BillingAddressTaxNo=TaxNo,@BillingAddressBillingName=BillingAddress.BillingName, 	@BillingAddress=BillingAddress.Address, @BillingCountryID=BillingAddress.CountryID ,@BillingCityID=BillingAddress.CityID, @BillingCountyID=BillingAddress.CountyID from CustomerAddress as BillingAddress (NOLOCK) where   '



		IF CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) <> 0
			SELECT @SQLORDER += ' CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
		ELSE
			SELECT @SQLORDER += ' CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''

		/* fatura adresi 0 geldiğinde (varsa)teslimat adresi fatura adresi olarak atansın. ismail6326 */
		IF CAST(isnull(@DeliveryAddressID, 0) AS NVARCHAR(50)) <> 0
			SELECT @SQLORDER += ' AND customerAddressId=''' + CAST(@DeliveryAddressID AS NVARCHAR(50)) + ''' '
		
		SELECT @SQLORDER += ' order by BillingAddress desc '	
		
		IF (CAST(isnull(@DeliveryAddressID, 0) AS NVARCHAR(50)) = 0 and @DBName='b2bzeno')
		begin
		SELECT @SQLORDER += '
		set @DeliveryAddress = @BillingAddress
		set @DeliveryAddressID = @BillingAddressID
		set @DeliveryCountyID = @BillingCountyID
		set @DeliveryCityID = @BillingCityID
		set @DeliveryCountryID = @BillingCountryID
		set @DeliveryAddressAppRowID = @BillingAddressAppRowID
		
		' 
		end

	END



	IF CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) <> 0
		SELECT @SQLORDER += '
					Declare @IntegrationCurrencyID int
					select top 1  @IntegrationCurrencyID=ISNULL(IntegrationCurrencyID,0)  from DealerSettings (NOLOCK)
					If (@IntegrationCurrencyID<>0)
					BEGIN
						SELECT TOP 1 @ExchangePriceOrder=Currency.SalePrice,@CurrencyIDOrder=CurrencyID FROM Currency (NOLOCK) where Currency.CurrencyID =@IntegrationCurrencyID
					END
					ELSE
					BEGIN
						SELECT TOP 1 @CompanyCurrencyID=CompanyCurrencyID  FROM Company (NOLOCK) where CompanyID=' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + '
						SELECT TOP 1 @Saleprice=isnull(Currency.SalePrice,1)   FROM Currency (NOLOCK) where Currency.CurrencyID=@CompanyCurrencyID
						set @ExchangePriceOrder=@Saleprice
						set @CurrencyIDOrder=@CompanyCurrencyID

					END '



	SET @SQLORDER += '  DECLARE 	@ShippingTaxRatio float=0, @PosManagementRatio float=0,@PosManagementRatioDiscount float=0, @ShippingTotal float =0 , @FreeShippingMinPrice float =0,@CartTotal float=0, @DesiPrice float=0, @ShippingCostTotal float=0'



IF isnull(@DeliveryAddressID, 0) <> 0
	
/* ülke, il, ilçe bazlı desi hesaplama -> ismail 71225 */
IF @DBName='work1' or @DBName='b2bhizlikartus' or @DBName='b2bavrupaforklift' or @DBName='b2bkocaeller' or @DBName='b2byolhanendustri' or @DBName='b2bolusum'
  /* or (@ParameterOrderS & power(CONVERT(BIGINT, 2), 54) = power(CONVERT(BIGINT, 2), 54)) */
BEGIN
	DECLARE @shippingCalculationTypeID INT;
	DECLARE @SQLSCT NVARCHAR(MAX);

	SET @SQLSCT = '
		SELECT @out = ShippingCalculationTypeID
		FROM ' + @DBNameQ + '.dbo.ShippingCompany
		WHERE ID = ' + CAST(@ShippingCompanyID AS NVARCHAR(10)) + '
	';

	EXEC sp_executesql 
		  @SQLSCT,
		  N'@out INT OUTPUT',
		  @out = @shippingCalculationTypeID OUTPUT;

	/* önceki */
	/* IF @shippingCalculationTypeID = 1 - hesap tipi desiye göreyse desi hesabına gir */
	/* SET @SQLORDER += ' */
	/* SELECT @DesiPrice = SUM(ISNULL(TBL.price, 0)) */
	/* FROM */
	/* ( */
	/* SELECT */
	/* ( */
	/* SELECT TOP 1 */
	/* ISNULL(SP.Price, 0) */
	/* FROM ShippingPrice SP */
	/* INNER JOIN Region R */
	/* ON R.ID = SP.RegionID */
	/* INNER JOIN CustomerAddress CA */
	/* ON CA.CustomerAddressID = ' + CAST(@DeliveryAddressID AS NVARCHAR(50)) + ' */
	/* WHERE */
	/* ( */
	/* (R.ByCountry = 0 AND SP.CountryID = CA.CountryID) */
	/* OR */
	/* (R.ByCountry = 1 AND SP.CityID   = CA.CityID) */
	/* OR */
	/* (R.ByCountry = 2 AND SP.CountyID = CA.CountyID) */
	/* ) */
	/* AND cartdetail.quantity * ISNULL(product.ProductDesi, 1) BETWEEN SP.MinDesi AND SP.MaxDesi */
	/* AND SP.ShippingCompanyID = ' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + ' */
	/* ) AS price */
	/* FROM cartdetail */
	/* INNER JOIN product */
	/* ON product.ProductID = cartdetail.ProductID */
	/* WHERE */
	/* CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' */
	/* AND CartType = 0 */
	/* AND (cartdetail.Active is null or cartdetail.Active = 1) */
	/* ) AS TBL */
	/* '; */

	IF @shippingCalculationTypeID = 1 /* hesap tipi desiye göreyse desi hesabına gir */
	SET @SQLORDER += '
		declare @TotalDesi decimal (18,2)
		SELECT 
			@TotalDesi = SUM(
				cartdetail.Quantity * ISNULL(product.ProductDesi, 1)
			)
		FROM cartdetail
		INNER JOIN product 
			ON product.ProductID = cartdetail.ProductID
		WHERE 
			CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			AND CartType = 0
			AND (cartdetail.Active IS NULL OR cartdetail.Active = 1);

		SELECT 
			TOP 1
			@DesiPrice = ISNULL(SP.Price, 0)
			FROM ShippingPrice SP
			INNER JOIN Region R
				ON R.ID = SP.RegionID
			INNER JOIN CustomerAddress CA
				ON CA.CustomerAddressID = ' + CAST(@DeliveryAddressID AS NVARCHAR(50)) + '
			WHERE 
				(
					(R.ByCountry = 0 AND SP.CountryID = CA.CountryID)
					OR
					(R.ByCountry = 1 AND SP.CityID   = CA.CityID)
					OR
					(R.ByCountry = 2 AND SP.CountyID = CA.CountyID)
				)
			AND @TotalDesi BETWEEN SP.MinDesi AND SP.MaxDesi
			AND SP.ShippingCompanyID = ' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + '	
	';

	IF (@DBName = 'work1'/* or @DBName='b2btiryakilerotomotiv'*/) /* and @shippingCalculationTypeID <> 3 - ürün bazlı shippingCost (ürün sabit kargo ücreti) toplamı hesaplanıyor. bedava kargo değilse hesapla. */
	SET @SQLORDER += '
		SELECT 
			@ShippingCostTotal = SUM(
				cartdetail.Quantity * ISNULL(product.ShippingCost, 0)
			)
		FROM cartdetail
		INNER JOIN product 
			ON product.ProductID = cartdetail.ProductID
		WHERE 
			CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			AND CartType = 0
			AND (cartdetail.Active IS NULL OR cartdetail.Active = 1);
	'
END		
		
ELSE
BEGIN	
		SET @SQLORDER += '
		SELECT @DesiPrice=SUM(ISNULL(TBL.price,0)) FROM 
	(SELECT	 (cartdetail.quantity * (SELECT	  ISNULL(Price, 0)	FROM ShippingPrice (NOLOCK) WHERE CountryID = (SELECT	  CountryID
	FROM CustomerAddress (NOLOCK) WHERE CustomerAddressID = ' + CAST(@DeliveryAddressID AS NVARCHAR(50)) + ') AND (ISNULL(product.ProductDesi, 1)) BETWEEN MinDesi AND MaxDesi)) as price
	FROM cartdetail (NOLOCK) INNER JOIN product (NOLOCK) ON Product.ProductID = cartdetail.ProductID WHERE CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''') TBL
	'
END


	IF isnull(@ShippingCompanyID, 0) <> 0
		SET @SQLORDER += ' select @ShippingTaxRatio=ShippingCompany.TaxRatio,@FreeShippingMinPrice=ISNULL(FreeShippingMinPrice,0)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1),	@ShippingTotal=
			Case ISNULL(ShippingCalculationTypeID,1)
  when 1 then
    cast((isnull(@DesiPrice,0) + isnull(@ShippingCostTotal,0))*(1+ isnull(TaxRatio ,0)/100)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) as decimal (18,2))
			
  else
cast((isnull(FixedPrice,0) + isnull(@ShippingCostTotal,0))*(1+ isnull(TaxRatio ,0)/100)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) as decimal (18,2))
			

  End 
			FROM            .dbo.ShippingCompany (NOLOCK)
			inner join Currency (NOLOCK) on ShippingCompany.CurrencyID=Currency.CurrencyID
			where   ShippingCompany.Active=1 and ID=' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + ' '



	IF isnull(@PosManagementRatioID, 0) <> 0
	BEGIN
		SET @SQLORDER += ' 
		Select @PosManagementRatio=PosManagementRatio.Ratio ,@PosManagementRatioDiscount=PosManagementRatio.Discount FROM PosManagement (NOLOCK)
Inner join  _TestShopproMain.dbo.Bank (NOLOCK) on _TestShopproMain.dbo.Bank.BankID=PosManagement.BankID 
INNER JOIN PosManagementRatio (NOLOCK)  ON PosManagementRatio.PosManagementID = PosManagement.ID
	WHERE PosManagementRatio.ID=' + CAST(@PosManagementRatioID AS NVARCHAR)



		SELECT @SQLORDER += ' SET	@OrderStatusID=10'
	END



	IF CAST(@DeliveryAddressID AS NVARCHAR(50)) <> 0 /* and isnull(@SendDeliveryAddressIfDifferent,0) =0 */
		SELECT @SQLORDER += '

			SELECT @DeliveryAddressAddressCode=DeliveryAddress.AddressCode, @DeliveryAddressAppRowID=AppRowID,@DeliveryAddressFirstName= DeliveryAddress.FirstName, @DeliveryAddressLastName=DeliveryAddress.LastName ,	@DeliveryAddress=DeliveryAddress.Address, 
			@DeliveryAddressCompanyName=DeliveryAddress.CompanyName,@DeliveryCountryID=DeliveryAddress.CountryID ,@DeliveryCityID=DeliveryAddress.CityID, @DeliveryCountyID=DeliveryAddress.CountyID,@DeliveryAddressPhoneNumber=DeliveryAddress.PhoneNumber,@DeliveryAddressDistrictID=DeliveryAddress.DistrictID
		from CustomerAddress as DeliveryAddress (NOLOCK) where CustomerAddressID = ' + CAST(@DeliveryAddressID AS NVARCHAR(50)) + '
	
		'

	

	/* IF @DepotID=1 */
	/* SET @SQLORDER+=' set @NoTax=1 ' */
	/* else IF @DepotID=-1 */
	/* SET @SQLORDER+=' set @NoTax=0 ' */
	/**/
	SELECT @SQLORDER += 
		'
		INSERT INTO [Order]
		(
			BillingAddressAppRowID,
			DeliveryAddressAppRowID,
			AddressCode,
			PlatformID,
			CompanyID,
			ExchangePrice,
			CurrencyID,
			ExchangePriceOrder,
			CurrencyIDOrder,
			UserAccountID,
			ExpiryPeriod,
			OrderContract,
			Total,
			Discount1,
			Discount2,
			Discount3,
			Discount4,
			OrderReferenceNo,
			OrderNote,
			StaffOrderNote,
			DeliveryDate,
			LicenceFormID,
			OrderDate,
			ShippingCompanyID,
			OrderStatusID,
			CustomerID,
			PaymentMethodID,
			DeliveryAddressID,
			MarketPlaceCode,
			BillingAddressID,
			DeliveryAddress,
			DeliveryAddressFirstName,
			DeliveryAddressLastName,
			DeliveryAddressCompanyName,
			DeliveryCountryID,
			DeliveryCityID,
			DeliveryCountyID,
			BillingAddress,
			BillingCountryID,
			BillingCityID,
			BillingCountyID,
			ShippingPrice,
			ShippingTaxRatio,
			BillingName,
			PriceInText,
			TaxOffice,
			TaxNo,
			PhoneNumber,
			BillingDistrictID,
			DeliveryDistrictID,
			BonusAmount,
			PromotionalDiscount,
			CouponCode,
			CouponChangeID,
			OrderByUserAccount,
			Container,
			CouponValue,
			BookID,
			ProposalName,
			OrderType,
			UseGift,
			CartID,
			HasPromotion,
			CartType
		)
		'



	/**/
	SELECT @SQLORDER += 'SELECT 
		distinct
		@BillingAddressAppRowID, 
		@DeliveryAddressAppRowID,
		@DeliveryAddressAddressCode,
		Customer.PlatformID,
		Customer.CompanyID,
		@Saleprice,
		@CompanyCurrencyID,
		@ExchangePriceOrder,
		@CurrencyIDOrder,
		@UserAccountID,isnull(Company.ExpiryPeriod,0), ''' + REPLACE(CAST(@OrderContract AS NVARCHAR(max)), '''', '''''') + ''' ,
		Cast(' + CAST(@Total AS NVARCHAR(50)) + '/@Saleprice as decimal(18,2)) as Total,'



	IF @DBName = 'b2bSgs' /* Ender Sgs de entegrasyon da kalem bazında değil toplam bazda iskonto yapıldığı için bu yapılmıştı */
		SELECT @SQLORDER += '' + cast(@CustomerDiscount1 AS NVARCHAR(8)) + ' as CustomerDiscount1,
		' + cast(@CustomerDiscount2 AS NVARCHAR(8)) + ' as CustomerDiscount2,
		' + cast(@CustomerDiscount3 AS NVARCHAR(8)) + ' as CustomerDiscount3,'
	ELSE
		SELECT @SQLORDER += '0 as CustomerDiscount1,0 as CustomerDiscount2,0 as CustomerDiscount3,'



	SELECT @SQLORDER += '
		0,
		@Code,
		''' + isnull(REPLACE(CAST(@OrderNote AS NVARCHAR(max)), '''', ''''''), '') + ''',''' + isnull(REPLACE(CAST(@StaffOrderNote AS NVARCHAR(500)), '''', ''''''), '') + ''',''' + isnull(CAST(@DeliveryDate AS NVARCHAR(max)), getdate()) + ''',null, GETDATE(), 	' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + ', @OrderStatusID,Customer.CustomerID, ' + CAST(@PaymentMethodID AS NVARCHAR) + 'AS PaymentMethodID,
		@DeliveryAddressID, 
		''' + REPLACE(CAST(isnull(@MarketPlaceCode, '') AS NVARCHAR(250)), '''', '''''') + ''',
		@BillingAddressID,
		@DeliveryAddress,
		@DeliveryAddressFirstName,
		@DeliveryAddressLastName,
		@DeliveryAddressCompanyName,
		@DeliveryCountryID, 
		@DeliveryCityID,
		@DeliveryCountyID,
		@BillingAddress, 
		@BillingCountryID,
		@BillingCityID,
		@BillingCountyID,
		' + CAST(@ShippingPrice AS NVARCHAR(50)) + ',' + CAST(@ShippingTaxRatio AS NVARCHAR(50)) + ',
		case isnull(@BillingAddressBillingName,'''')
		when '''' then Customer.FirstName + '' '' + Customer.LastName
		else @BillingAddressBillingName
		End As BillingName,
		''' + REPLACE(@PriceInText, '''', '''''') + 
		''',
		@BillingAddressTaxOffice,
		@BillingAddressTaxNo,
		case when isnull(@DeliveryAddressPhoneNumber,'''')<>'''' then @DeliveryAddressPhoneNumber else customer.phonenumber end ,
		@BillingAddressDistrictID,
		@DeliveryAddressDistrictID,
		' + CAST(@BonusAmount AS NVARCHAR) + ' as BonusAmount, 
		' + CAST(@PromotionalDiscount AS NVARCHAR) + ' as PromotionalDiscount,
		@CouponCode,
		@CouponChangeID, '



	IF @UserAccountID = '00000000-0000-0000-0000-000000000000'
		SELECT @SQLORDER += '0,'
	ELSE
		SELECT @SQLORDER += '1,'



	SELECT @SQLORDER += '
		''' + isnull(REPLACE(CAST(@Container AS NVARCHAR(max)), '''', ''''''), '') + ''', 
		' + CAST(isnull(@CouponRatio, 0) AS NVARCHAR(50)) + ',
		0,
		'''',
		0,
		' + CAST(@UseGift AS NVARCHAR(10)) + ',
		' + CAST(isnull(@CartID, 0) AS NVARCHAR(50)) + ',' + CAST(@HasPromotion AS NVARCHAR(1))



	SELECT @SQLORDER += '  , ' + CAST(isnull(@CartType, 0) AS NVARCHAR(50)) + ' as CartType'



	SELECT @SQLORDER += ' 
			 FROM  Customer with (nolock) LEFT OUTER JOIN
			 Company (NOLOCK) ON Customer.CompanyID = Company.CompanyID 
  			 WHERE Customer.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	SELECT @SQLORDER += ' SET @LASTID=SCOPE_IDENTITY()
		


		DECLARE @ShippingPrice float

		 SELECT @ShippingPrice=isnull(ShippingPrice,0) from [order] (NOLOCK) where ID=@LASTID'



	/*Detail Order Başlangıcı */
	SELECT @SQLORDER2 = '

		 if not @LASTID>0 
		 return

		 update [order] set OldOrderID=@LASTID where ID=@LASTID

		 IF OBJECT_ID(''tempdb..#PROVAORDER'') IS NOT NULL DROP TABLE #PROVAORDER
'



	/*Detail Order Bitisi */
	/* PROVAORDER başlangıcı Orderdetail oluşturma alanı*/
	SELECT @SQLORDER2 += ' 
		
			SELECT distinct '



	IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
	BEGIN
		SELECT @SQLORDER2 += '' + CAST(@PaymentMethodID AS NVARCHAR) + 'AS PaymentMethodID,'
	END



	SELECT @SQLORDER2 += 'Cartdetail.CustomerID,
			Price.RetailPriceCurrencyID,
			Price.RetailPrice,
			Null as ProductNameWithNoCode,
			CartDetail.PromotionID,
			iif(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iif(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))) as FixedPurchaseCount,
			CartDetail.ProductOptionIDS,
			CartDetail.ProductNote,
			@LASTID as OrderID,
			CartDetail.ProductID,
			iif(' + cast(@NoTax AS NVARCHAR(8)) + '=1,0,isnull(Product.TaxRatio,0)) as TaxRatio,
			(isnull(Discount.Expiry,0))+(isnull(Champaign.AddExpiry,0)) as Expiry, 
			CartDetail.ProductVariationID,
			CartDetail.VariationID,Currency.' + @PriceByQ + ' as ExchangePrice, 
			@Saleprice as ExchangePriceToChange,
			Currency.CurrencyID,@CompanyCurrencyID as CurrencyIDToChange,
			Price.DepotCode,
			Price.PriceChangeID,
			Price.PriceValue,
			'



	/*Sorgu Türüne Göre Alan Değerleri Belirleniyor*/
	BEGIN /*  */
		IF (@ProductSQLType = 1) /* sgs kullanıyor*/
		BEGIN
			SET @SQLORDER2 += '
				case 
				when GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.3000'') Then
				CAST(ISNULL(iif(isnull(Price.PriceValue,0)=0,Price.Price,Price.PriceValue),0) * ' + cast(@ExtraIncreaseRate AS NVARCHAR(8)) + ' 	+isnull(Optionprice,0)/(1+ISNULL(Product.Taxratio,0)*0.01)*(100-ISNULL(cast(Price.PriceRatio as decimal(18,6)),0))/100
				AS DECIMAL(18,6))	

				else
					CAST(ISNULL(Price.Price * ' + cast(@ExtraIncreaseRate AS NVARCHAR(8)) + ' 	+isnull(Optionprice,0)/(1+ISNULL(Product.Taxratio,0)*0.01),0) AS DECIMAL(18,6))
				End As Price, 
				'
			/* IF @DepotID=1 -b2baktenikoto için yaptık */
			/* SET @SQLORDER2 +=' CEILING(CartDetail.Quantity  * (isnull(OrderRule.Ratio,0)/100)) ' */
			/* else IF @DepotID=-1 */
			/* SET @SQLORDER2 +=' (CartDetail.Quantity-CEILING(CartDetail.Quantity  * (isnull(OrderRule.Ratio,0)/100))) ' */
			/* else */
			SET @SQLORDER2 += ' CartDetail.Quantity'
			SET @SQLORDER2 += '* iif(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iif(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))) as Quantity,'
			

	if(@ParameterOrders&power(CONVERT(bigint,2),57)=power(CONVERT(bigint,2),57)) /*ferit*/
	begin
    SET @SQLORDER2 += '
            IIF(ISNULL(cartdetail.SpecialDiscount4,0)>0 or ISNULL(cartdetail.SpecialDiscount5,0)>0,0,ISNULL(' + cast(@CustomerDiscount AS NVARCHAR(8)) + ',0) + ISNULL(Discount.AdditionalDiscount,0)) Discount1,
            '
			end
	ELSE
	begin
    SET @SQLORDER2 += '
            ISNULL(' + cast(@CustomerDiscount AS NVARCHAR(8)) + ',0) + ISNULL(Discount.AdditionalDiscount,0) Discount1,
            '
			end
			
		


			SET @SQLORDER2 += '		ISNULL(' + cast(@CompanyExtraDiscount AS NVARCHAR(8)) + ',0) Discount2,
					ISNULL(' + cast(@CustomerGroupDiscount AS NVARCHAR(8)) + ',0) Discount3,
					ISNULL(Discount.discount1,0) Discount4,
					ISNULL(Discount.discount2,0) Discount5,
					ISNULL(Discount.discount3,0) Discount6,
					ISNULL(Discount.discount4,0) Discount7,
					ISNULL(Discount.discount5,0) Discount8,
					'
			/* b2bsaygılı için yapıldı vadeli fiyat olarak sepete ürün attıysa discount.discount6 oran geliyor*/
			SET @PaymentType = 0 /* FCS Discount.discount6 kullanıyor. Saygılı b4b geçerse inceleriz */



			IF @PaymentType = 0
				SET @SQLORDER2 += 'ISNULL(Discount.discount6,0) Discount9, '
			ELSE
				SET @SQLORDER2 += '0 as Discount9, '



			SET @SQLORDER2 += '
					ISNULL(cartdetail.SpecialDiscount4,0) Discount10,
					ISNULL(cartdetail.SpecialDiscount5,0) Discount11,
					CAST(iIF(@CouponCode<>'''' or cartdetail.promotionID>0,ISNULL(cartdetail.SpecialDiscount6,0),0) as DECIMAL(18,6)) Discount12,
					ISNULL(' + CAST(isnull(@PaymentMethodDiscount1, 0) AS NVARCHAR(50)) + ',0) Discount13,
					ISNULL(' + CAST(isnull(@PromotionalDiscount, 0) AS NVARCHAR(50)) + ',0) Discount14,
					0 Discount15'
		END



		IF (@ProductSQLType = 4)
		BEGIN
			SET @SQLORDER2 += '
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue,
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'



			IF @ParameterCompany & 1 = 1
				SELECT @SQLORDER2 += ' and 1<>1 '
			ELSE IF @ParameterAdmin & power(2, 29) = POWER(2, 29)
			BEGIN
				SELECT @SQLORDER2 += ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and ' + CAST(@ParameterCompany AS NVARCHAR(10)) + '&1<>1'
			END



			SELECT @SQLORDER2 += ',Price.PriceValue,Price.Price)* ' + cast(@ExtraIncreaseRate AS NVARCHAR(8)) + '   + ISNULL(Optionprice, 0)  * (IIF(' + cast(@NoTax AS NVARCHAR(8)) + ' = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100) '



			SET @SQLORDER2 += '
			AS DECIMAL(18,6))
			AS Price,
				  	'
			/* IF @DepotID=1 */
			/* SET @SQLORDER2 +=' CEILING(CartDetail.Quantity  * (isnull(OrderRule.Ratio,0)/100)) ' */
			/* else IF @DepotID=-1 */
			/* SET @SQLORDER2 +=' (CartDetail.Quantity-CEILING(CartDetail.Quantity  * (isnull(OrderRule.Ratio,0)/100))) ' */
			/* else */
			SET @SQLORDER2 += ' CartDetail.Quantity'
			SET @SQLORDER2 += ' * iif(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iif(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))) as Quantity,'
			
			DECLARE @SpecialDiscount4Condition NVARCHAR(200) = ''
if(@ParameterOrders&power(CONVERT(bigint,2),57)=power(CONVERT(bigint,2),57))  /*ferit*/
begin
    SET @SpecialDiscount4Condition = ' or ISNULL(cartdetail.SpecialDiscount4,0)>0 or ISNULL(cartdetail.SpecialDiscount5,0)>0 '
end
			
			SET @SQL21 = '
					(
					  SELECT
					   Cast(isnull(Deger,0) as Decimal(18,6))
					  FROM ' + @ShopproMain + '.dbo.FnSplitDiscounts
			 				(		 
							  
							 CAST(IIF( ' + @DiscountOptionString13 + @DiscountOptionString + ' ,0,ISNULL(Price.PriceRatio,0)) AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + @DiscountOptionString + @SpecialDiscount4Condition+ ',0,ISNULL(' + cast(@CustomerDiscount AS NVARCHAR(8)) + ',0)+ ISNULL(Discount.AdditionalDiscount,0)) AS NVARCHAR(50))+'',''+
							  CAST(ISNULL(' + cast(@CompanyExtraDiscount AS NVARCHAR(8)) + ',0) AS NVARCHAR(50))+'',''+
			
							  CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(Discount.discount1,0)) AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(Discount.discount2,0)) AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(Discount.discount3,0)) AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(Discount.Discount4,0)) AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + 
				@DiscountOptionString + ',0,ISNULL(Discount.discount5,0)) AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(Discount.discount6,0)) AS NVARCHAR(50))+'',''+'
			/* set @PaymentType=0 -FCS Discount.discount6 kullanıyor. Saygılı b4b geçerse inceleriz */
			/* if @PaymentType=0 */
			/* SET @SQL21+='cast(ISNULL(Discount.discount6,0) as nvarchar(50))+'',''+' */
			/* else */
			/* SET @SQL21+='CAST(0 as NVARCHAR(50))+'',''+' */
			/*  ferit altta discountoption !=5 kontrolu koydu sorun olursa bildirin
					detaylı çözüm yapılacak*/
			SET @SQL21 += '
					
							CAST(ISNULL(cartdetail.SpecialDiscount4,0) AS NVARCHAR(50))+'',''+
							  CAST(ISNULL(cartdetail.SpecialDiscount5,0) AS NVARCHAR(50))+'',''+
							  CAST(CAST(iIF(@CouponCode<>'''' or cartdetail.promotionID>0,ISNULL(cartdetail.SpecialDiscount6,0),0) as DECIMAL(18,6)) AS NVARCHAR(50))+'',''+


							  CAST(
							  
							  IIF(((' + @DiscountOptionString + ') and ' + cast(@DiscountOption AS NVARCHAR) + '!=5 ),0,
							  IIF((' + cast(@PaymentMethodID AS NVARCHAR) + '=1 or ' + cast(@PaymentRecordType AS NVARCHAR) + ' = 4),isnull(Brand.Ratio,0)*(-1),iif(' + cast(@PaymentMethodID AS NVARCHAR) + '=2,isnull(Brand.TransferRatio,0)*(-1),0)
							  )
							  ) AS NVARCHAR(50))+'',''+


							  
							  CAST(ISNULL(@PosManagementRatioDiscount,0) AS NVARCHAR(50))+'',''+
							  CAST(ISNULL(' + CAST(isnull(@PaymentMethodDiscount1, 0) AS NVARCHAR(500)) + 
				',0) AS NVARCHAR(50))+'',''+
							  CAST(ISNULL(cartdetail.PromotionDiscount,0) AS NVARCHAR(50))+'',''+

							  CAST(IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount1 AS NVARCHAR(8)) + ') AS NVARCHAR(50))+'',''+
							  CAST(IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount2 AS NVARCHAR(8)) + ') AS NVARCHAR(50))+'',''+ '



			IF @ParameterCompany & power(2, 9) = power(2, 9)
				SELECT @SQL21 += ' CAST(0 AS NVARCHAR(50))+'',''+ '
			ELSE
				SELECT @SQL21 += ' CAST(IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount3 AS NVARCHAR(8)) + ') AS NVARCHAR(50))+'',''+ '



			IF @ParameterAdmin & power(2, 20) <> POWER(2, 20)
			BEGIN
				SELECT @SQL21 += ' CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(CompanyBrandCategory.BrandDiscount1,0)) AS NVARCHAR(50))+'',''+ '
			END



			SELECT @SQL21 += ' CAST(IIF(' + @DiscountOptionString + ',0,ISNULL(CompanyBrand.BrandDiscount1,0)) AS NVARCHAR(50))


			  				)
							where isnull(Deger,0)<>0
					  ORDER BY 
 '



			DECLARE @Don INT = 1;



			WHILE @Don < 16
			BEGIN
				SET @SQL1 += @SQL21 + ' Deger DESC
					  OFFSET ' + Cast(@Don - 1 AS NVARCHAR(500)) + ' ROWS 
					  FETCH NEXT 1 ROWS ONLY) as Discount' + Cast(@Don AS NVARCHAR(500))



				IF @Don < 15
					AND @Don < 8
					SET @SQL1 += + ','
				ELSE IF @Don < 15
					SET @SQL1 += + ','
				SET @Don = @Don + 1;
			END
		END
	END



	/*Sorgu Türüne Göre Alan Değerleri Belirleme Bitişi*/
	SELECT @SQL2 += ' 
		,ISNULL(Discount.CompanyID,0) as CompanyDiscountID,Cartdetail.DepotID,Price.PriceCode,CartDetail.CustomerAddressID
		INTO #PROVAORDER
		From CartDetail with (nolock)
		INNER JOIN	Customer with (nolock) ON Customer.CustomerID = CartDetail.CustomerID 
		LEFT OUTER JOIN  Company with (nolock) ON Customer.CompanyID = Company.CompanyID  
		INNER JOIN ProductVariation with (nolock) ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID 
		INNER JOIN Product with (nolock) ON ProductVariation.ProductID = Product.ProductID 
		LEFT JOIN Brand with (nolock) on Product.BrandID=Brand.BrandID
		'



	/*Sorgu Türüne Göre İlişkiler Belirleniyor*/
	BEGIN
		IF (@ProductSQLType = 1)
		BEGIN
			SET @SQL2 += 'INNER JOIN Price with (nolock) ON CartDetail.PriceID = Price.PriceID AND Price.CustomerGroupID = Customer.CustomerGroupID '
		END



		IF (@ProductSQLType = 4)
		BEGIN
			/*  */
			SELECT @SQL2 += ' INNER JOIN Price with (nolock) ON CartDetail.PriceID=Price.PriceID '
		END
	END



	/* IF @DepotID=1 */
	/* SET @SQL2+=' INNER JOIN  OrderRule ON Product.BrandID = OrderRule.BrandID AND OrderRule.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) */
	/* else -kurala göre aktarıyor. Çok kritik bu yapı kullanmayanlar @depot sıfır geliyor */
	/* SET @SQL2+=' LEFT OUTER JOIN  OrderRule ON Product.BrandID = OrderRule.BrandID AND OrderRule.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) */
	IF @ParameterAdmin & power(2, 20) = POWER(2, 20)
		SELECT @SQL2 += ' Left join CompanyBrand with (nolock) on Product.ProductID=CompanyBrand.ProductID  '
	ELSE
	BEGIN
		SELECT @SQL2 += ' Left join CompanyBrand with (nolock) on Product.BrandID=CompanyBrand.BrandID  AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)



		SELECT @SQL2 += ' 
				Left join ProductCategory (NOLOCK) on  ProductCategory.ProductID=Product.ProductID 
				LEFT JOIN CompanyBrand (NOLOCK) as CompanyBrandCategory
				ON ProductCategory.CategoryID = CompanyBrandCategory.CategoryID  and CompanyBrandCategory.CompanyID=' + CAST(@CompanyID AS NVARCHAR)
	END



	SET @SQL3 = ''
	SET @SQL3 += '
		INNER JOIN ProductLanguage with (nolock) ON Product.ProductID = ProductLanguage.ProductID  and ProductLanguage.LanguageCode =''' + @LanguageCodeS + '''
		INNER JOIN	Currency (NOLOCK) ON isnull(Price.CurrencyID,Product.CurrencyID) = Currency.CurrencyID 
		LEFT JOIN Discount with (nolock) ON ISNULL(Product.ProductDiscountID, 0) = IIF(ISNULL(Discount.ProductDiscountID2, 0) <> 0, ISNULL(Discount.ProductDiscountID, ISNULL(Product.ProductDiscountID, 0)), ISNULL(Discount.ProductDiscountID, 0)) '

	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 30) = power(CONVERT(BIGINT, 2), 30) /*Çapraz iskonto da ürün iskonto 2 kullan*/
	BEGIN
		SELECT @SQL3 += '   AND ISNULL(Product.ProductDiscountID2, 0) = IIF(ISNULL(Discount.ProductDiscountID, 0) <> 0, ISNULL(Discount.ProductDiscountID2, ISNULL(Product.ProductDiscountID2, 0)), ISNULL(Discount.ProductDiscountID2, 0)) '
	END





	IF @CompanyID <> 0
		SELECT @SQL3 += ' and 
						 (ISNULL(Discount.CompanyID,0) = ' + CAST(@CompanyID AS NVARCHAR) + '
						 or 
						 Discount.CustomerDiscountID= Company.CustomerDiscountID )
						 '



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 36) = power(CONVERT(BIGINT, 2), 36) /* ferit ekledi ödeme tipine göre sipariş*/
	BEGIN
		SELECT @SQL3 += '   and Discount.PaymentRecordID=' + CAST(@PaymentRecordType AS NVARCHAR)
	END



	SET @SQL3 += '
		LEFT OUTER JOIN	 Champaign ON Customer.CustomerChampaignID = Champaign.CustomerChampaignID AND Product.ProductChampaignID = Champaign.ProductChampaignID
		LEFT JOIN 
		(
			SELECT Sum(price) as OptionPrice,CartDetail.ID,CartDetail.ProductID From ProductOption
			LEFT JOIN CartDetail ON ProductOption.ProductID=CartDetail.ProductID AND '



	/* MASPAR için yapıldı. Eğer CartAdmin ise sipariş verdiğinde companyID ye göre verecek. Böylece sepette ki tüm ürünler sipariş verilecek. Admin değil ise customerID ye göre, yani sadece kendi sepetinde ki ürünleri sipariş verecek. */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL3 += ' CartDetail.CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
	ELSE
		SET @SQL3 += ' CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '




				SET @SQL3 += ' 	WHERE ProductOption.VariationValueID IN (
			SELECT CAST(value AS int) FROM STRING_SPLIT(CartDetail.ProductOptionIDS, '',''))
			GROUP BY CartDetail.ProductID, CartDetail.ID
		) AS tbloption ON tbloption.ID = CartDetail.ID
		WHERE ISNULL(CartDetail.Active, 1) = 1 AND IsNull(Product.IsBundle, 0) = 0 AND ISNULL(Product.Active, 0) = 1 AND'



	/* MASPAR için yapıldı. Eğer CartAdmin ise sipariş verdiğinde companyID ye göre verecek. Böylece sepette ki tüm ürünler sipariş verilecek. Admin değil ise customerID ye göre, yani sadece kendi sepetinde ki ürünleri sipariş verecek. */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL3 += ' CartDetail.CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
	ELSE
		SET @SQL3 += ' CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '



	/* IF @DepotID=-1 */
	/* SET @SQL3 +=' and (CartDetail.Quantity-CEILING(CartDetail.Quantity  * (isnull(OrderRule.Ratio,0)/100)))>0 ' */
	/* else if @DepotID=1 */
	/* SET @SQL3 +=' and (CEILING(CartDetail.Quantity  * (isnull(OrderRule.Ratio,0)/100)))>0 ' */
	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL3 += ' AND CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END



	/*  ferit yoruma aldı, ne işe yaradığını anlamadım ama teklifte CartType gelmiyor ama sepetteki değeri 1 olduğu için eşleşmiyor
		ELSE
			BEGIN
		SET @SQL3+=' and isnull(CartDetail.CartType,0)=0'
		END
		*/
	/* tehlikeli tam o sırada süre dolabilir bunu kaldırıyoruz buradan.-yeni b2c sisteminde SELECT aldığım için bunu aktifleştirdim. :Ersin */
	IF (ISNULL(@CartTime, 0) = 1)
		SET @SQL3 += ' AND DATEADD(minute,5,CartDetail.ExpiryDate) > GETDATE() '



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 35) = power(CONVERT(BIGINT, 2), 35)
		IF @DepotID <> 0
			SET @SQL3 += ' and Cartdetail.depotID=' + cast(@DepotID AS NVARCHAR(10)) + ''


IF @OrderStatusID <> 11
BEGIN
	SET @SQL3 += ' and isnull(Cartdetail.carttype,0)= 0 '
END
ELSE
BEGIN
	SET @SQL3 += ' and Cartdetail.carttype= 1 '
END


/*		
mustafa

	atlaspette promotiontype 6 olan promosyonlarda indirimi ezmediği için eklendi
*/
	IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
	BEGIN
		SELECT @SQL3 += '
IF EXISTS (
		SELECT TOP 1 promotiondetail.productID
		FROM Promotions(NOLOCK)
		INNER JOIN PromotionDetail(NOLOCK) ON Promotions.PromotionID = PromotionDetail.PromotionID
		INNER JOIN CartDetail(NOLOCK) ON PromotionDetail.ProductID = CartDetail.ProductID
		WHERE Promotions.PromotionTypeID = 6
			AND promotions.active = 1
			AND CartDetail.ProductID IN (
				SELECT ProductID
				FROM (
					SELECT c.ProductID
						,SUM(c.Quantity) OVER (PARTITION BY p.promotionID) Quantity
						,pd.MinQuantity
					FROM Promotions p(NOLOCK)
						inner join PromotionDetail pd (NOLOCK) on p.PromotionID = pd.PromotionID
						inner join CartDetail c (NOLOCK) on c.ProductID = pd.ProductID
					WHERE P.Active = 1
						AND customerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + 
			'''
				)a
				WHERE Quantity >= isnull(MinCartQuantity, 0)
				)
		)
				BEGIN
					UPDATE #PROVAORDER
					SET Discount1 = a.PromotionValue
						,Discount2 = ISNULL(PaymentMethod.Discount1,0)
						,Discount3 = 0
						,Discount4 = 0
						,Discount5 = 0
						,Discount6 = 0
						,Discount7 = 0
						,Discount8 = 0
						,Discount9 = 0
					FROM #PROVAORDER
					INNER JOIN (
						SELECT ProductID
							,PromotionValue
		FROM (
			SELECT ProductID
				,Quantity
				,PromotionValue
				,MinCartQuantity
						FROM (
							SELECT PromotionDetail.ProductID
								,SUM(#PROVAORDER.Quantity) OVER (PARTITION BY PromotionDetail.promotionID) AS Quantity
								,PromotionDetail.PromotionValue
								,Promotions.MinCartQuantity
							FROM #PROVAORDER
							INNER JOIN Product (NOLOCK) ON Product.ProductID = #PROVAORDER.ProductID
							INNER JOIN PromotionDetail (NOLOCK) ON (
									PromotionDetail.ProductID = #PROVAORDER.ProductID
									OR Product.BrandID = PromotionDetail.BrandID
									)
								AND PromotionDetail.PromotionID NOT IN (
									SELECT promotionID
									FROM promotions (NOLOCK)
									WHERE active = 0
									)
							INNER JOIN Promotions ON Promotions.PromotionID = PromotionDetail.PromotionID
								AND promotions.Active = 1
				) A
							WHERE Quantity >= isnull(MinCartQuantity,0)
							) a
						
						) a ON a.ProductID = #PROVAORDER.ProductID
					LEFT JOIN PaymentMethod (NOLOCK) ON PaymentMethod.ID = #PROVAORDER.PaymentMethodID
					WHERE #PROVAORDER.CustomerID = ''' 
			+ CAST(@CustomerID AS NVARCHAR(50)) + '''
END;
 '
	END



	SELECT @SQL3 += 
		'
		

		  DELETE #PROVAORDER FROM #PROVAORDER   LEFT OUTER JOIN
			(
			SELECT 
			MAX(CompanyDiscountID) AS RowId
			FROM #PROVAORDER
			) AS KeepRows ON #PROVAORDER.CompanyDiscountID = KeepRows.RowId
			WHERE KeepRows.RowId IS NULL;

	
			
		 INSERT 
		 INTO OrderDetail

		 (
			 RetailPriceCurrencyID,
			 RetailPrice,
			 ProductNameWithNoCode,
			 PromotionID,
			 FixedPurchaseCount,
			 ProductOptionIDS,
			 ProductNote,
			 OrderID,
			 ProductID,
			 TaxRatio,
			 Expiry ,
			 ProductVariationID,
			 VariationID,
			 ExchangePrice,
			 ExchangePriceToChange,
			 CurrencyID,
			 CurrencyIDToChange,
			 DepotCode,
			 PriceChangeID,
			 PriceValue,
			 Price,
			 Quantity,
			 Discount1,
			 Discount2,
			 Discount3,
			 Discount4,
			 Discount5,
			 Discount6,
			 Discount7,
			 Discount8,
			 Discount9,
			 Discount10,
			 Discount11,
			 Discount12,
			 Discount13,
			 Discount14,
			 Discount15,
			
			 DepotID,
			 PriceCode,
			 CustomerAddressID
		 )
		 '



	SELECT @SQL3 += '
				SELECT  
				RetailPriceCurrencyID,
				RetailPrice,
				cast(ProductNameWithNoCode as nvarchar(500)),
				PromotionID,
				FixedPurchaseCount,
				ProductOptionIDS,
				ProductNote,
				OrderID,
				ProductID,
				TaxRatio,
				Expiry ,
				ProductVariationID,
				VariationID, 
				ExchangePrice, 
				ExchangePriceToChange, 
				CurrencyID,
				CurrencyIDToChange,
				DepotCode,
				PriceChangeID,
				PriceValue,
				Price'
				
				if(isnull(@CommissionType,0)=1 and isnull(@PosManagementRatioID, 0) > 0)
				begin
				SELECT @SQL3 += '+ (Price * (@PosManagementRatio/100))' 
				end

				
				SELECT @SQL3 += ',
				Quantity,
				Discount1,
				Discount2,
				Discount3,
				Discount4,
				Discount5,
				Discount6,
				Discount7,
				Discount8,
				Discount9,
				Discount10,
				Discount11,
				Discount12,
				Discount13,
				Discount14,
				Discount15,
			
				DepotID,
				PriceCode,
				CustomerAddressID
			 FROM #PROVAORDER

			  '



	SET @SQL3 += 
		'
		   UNION ALL
		  SELECT 
		  null as RetailPriceCurrencyID,
			null as RetailPrice,
			 Null as ProductNameWithNoCode,
			 0 as PromotionID,
			 1 as FixedPurchaseCount,
			 null as ProductOptionIDS,
			 null as ProductNote,
			 @LASTID as OrderID,
			 -2 as ProductID,
			 '
			 IF @DBName = 'work1' or @DBName = 'b2bhizlikartus' or @DBName='b2bavrupaforklift' or @DBName='b2bkocaeller' or @DBName='b2byolhanendustri' or @DBName='b2bolusum'
				 SET @SQL3 +='
					isnull(@ShippingTaxRatio ,0) as TaxRatio,
				 '
			 ELSE
				 SET @SQL3 +='
					20 as TaxRatio,
				 '
			 SET @SQL3 +='
			 0 as Expiry,
			 NULL as ProductVariationID,
			 0 as VariationID,
			 @Saleprice as ExchangePrice,
			 @Saleprice as ExchangePriceToChange,
			 @CurrencyIDOrder as CurrencyID,
			 @CurrencyIDOrder as CurrencyIDToChange,
			 0 as DepotCode,
			 0 as PriceChangeID,
			 0 as PriceValue,
			 @ShippingTotal /(1+ isnull(@ShippingTaxRatio ,0)/100),
			 1 as Quantity,
			0,
			 0 as Discount2,
			 0 as Discount3,
			 0 as Discount4,
			 0 as Discount5,
			 0 as Discount6,
			 0 as Discount7,
			 0 as Discount8,
			 0 as Discount9,
			 0 as Discount10,
			 0 as Discount11,
			 0 as Discount12,
			 0 as Discount13,
			 0 as Discount14,
			 0 as Discount15,
			
			 0 as DepotID,
			 NULL as PriceCode,
			 0 as CustomerAddressID
			 where ( (' 
		+ cast(@Total AS NVARCHAR(50)) + ' ) <  @FreeShippingMinPrice/@ExchangePriceOrder  or @FreeShippingMinPrice=0) and (@ShippingTotal>0)
'



	/* Yukarıdaki where kısmında güncelleme yapıldı.06.10.2025 - Değişiklik olarak totalden shippingtotal i çıkardık. Berkay/Ferit*/
	IF isnull(@PosManagementRatioID, 0) > 0
		AND @DBName = 'b2bcagrulmann' /* Ender meer kulanmak istemedi şimdilik kapattım sonra gerekirse firma bazında kotrol ekleriz */
		SET @SQL3 += '
	      union all
  		  SELECT 
		  null as RetailPriceCurrencyID,
			null as RetailPrice,
		     Null as ProductNameWithNoCode,
		     0 as PromotionID,
			 1 as FixedPurchaseCount,
		     null as ProductOptionIDS,
		     null as ProductNote,
		     @LASTID as OrderID,
		     -1 as ProductID,
		     0 as TaxRatio,
		     0 as Expiry,
		     NULL as ProductVariationID,
		     0 as VariationID,
		     1 as ExchangePrice,
		     1 as ExchangePriceToChange,
		     1 as CurrencyID,
		     1 as CurrencyIDToChange,
			 0 as DepotCode,
			 0 as PriceChangeID,
		     0 as PriceValue, 
			 ' + cast(@Total AS NVARCHAR(50)) + 
			' * (@PosManagementRatio/100)  /1.2,
		     1 as Quantity,
			 0 as Discount1,
			 0 as Discount2,
			 0 as Discount3,
			 0 as Discount4,
			 0 as Discount5,
			 0 as Discount6,
			 0 as Discount7,
			 0 as Discount8,
			 0 as Discount9,
			 0 as Discount10,
			 0 as Discount11,
			 0 as Discount12,
			 0 as Discount13,
			 0 as Discount14,
			 0 as Discount15,
			
			 0 as DepotID,
			 NULL as PriceCode,
			 0 as CustomerAddressID
			 where @PosManagementRatio>0
			'



	SELECT @SQL0 = '

			Union All
			SELECT
			null as RetailPriceCurrencyID,
			null as RetailPrice,
			 NULL as ProductNameWithNoCode,
			 0 as PromotionID,
			 1 as FixedPurchaseCount,
			 null as ProductOptionIDS,
			 CartDetail.ProductNote as ProductNote,
			  @LASTID as OrderID,
			 tbl.ProductID,
			 IIF(' + cast(@NoTax AS NVARCHAR(8)) + '=1,0,isnull(Product.TaxRatio,0)),
			 0 as Expiry,
			 NULL as ProductVariationID,
			 0 as VariationID,
			Currency.' + @PriceByQ + ' as ExchangePrice, 
			@Saleprice,
			Currency.CurrencyID,
			' + CAST(@TotalCurrencyID AS NVARCHAR(1)) + 
		' as CurrencyIDToChange,
			 0 as DepotCode,
			 0 as PriceChangeID,
			 0 as PriceValue,
			 tbl.PromotionValue as Price,
			CartDetail.Quantity*tbl.MinQuantityToBeTaken as Quantity,
			 0 as Discount1,
			 0 as Discount2,
			 0 as Discount3,
			 0 as Discount4,
			 0 as Discount5,
			 0 as Discount6,
			 0 as Discount7,
			 0 as Discount8,
			 0 as Discount9,
			 0 as Discount10,
			 0 as Discount11,
			 0 as Discount12,
			 0 as Discount13,
			 0 as Discount14,
			 0 as Discount15,
			
			 0 as DepotID,
			 NULL as PriceCode,
			 0 as CustomerAddressID
FROM            PromotionDetail (NOLOCK) INNER JOIN
                         PromotionDetail AS tbl (NOLOCK) ON PromotionDetail.PromotionID = tbl.PromotionID INNER JOIN
                         CartDetail (NOLOCK) ON CartDetail.ProductID = PromotionDetail.ProductID INNER JOIN
                         Product (NOLOCK) ON CartDetail.ProductID = Product.ProductID INNER JOIN
                         Promotions (NOLOCK) ON PromotionDetail.PromotionID = Promotions.PromotionID and PromotionTypeID=3  and tbl.promoted=1 and Promotions.Active=1 INNER JOIN
						 Currency (NOLOCK) on Currency.CurrencyID=Product.CurrencyID
WHERE   '



	/* MASPAR için yapıldı. Eğer CartAdmin ise sipariş verdiğinde companyID ye göre verecek. Böylece sepette ki tüm ürünler sipariş verilecek. Admin değil ise customerID ye göre, yani sadece kendi sepetinde ki ürünleri sipariş verecek. OrderDetail */
	IF @ParameterCustomer & Power(2, 8) = power(2, 8)
		SET @SQL0 += '(CartDetail.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + ''')  '
	ELSE
		SET @SQL0 += '(CartDetail.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''')  '



	SET @SQL0 += '
AND (Product.IsBundle = 1) '
	SET @SQL4 = ''
	
	/* KUPON: _ProcCoupon 39 ile kontrol + indirim tutarı.
	   39 iç içe INSERT...EXEC kullandığı için sonuç #CouponResult39 tablosu üzerinden alınır. */
	IF @ParameterOrders & power(2,5) = power(2,5)/* and (@DBName = 'work1' or @DBName = 'b2bhepcazip' or @DBName = 'b2bzeno') */
	BEGIN
		DECLARE @CartCouponCode NVARCHAR(50)  = NULL,
	        @CartCouponSQL  NVARCHAR(MAX)

		SET @CartCouponSQL = N'
			SELECT TOP 1 @code = CouponCode
			FROM ' + QUOTENAME(@DBName) + N'.dbo.CartCoupon (NOLOCK)
			WHERE CustomerID = @cid
			  AND ISNULL(CouponCode, N'''') <> N'''''

		EXEC sp_executesql @CartCouponSQL,
			N'@cid NVARCHAR(50), @code NVARCHAR(50) OUTPUT',
			@cid  = @CustomerID,
			@code = @CartCouponCode OUTPUT

		IF @CartCouponCode IS NOT NULL
		BEGIN
		DECLARE @CouponDiscountValue DECIMAL(18,6) = 0,
				@CouponCodeValue     NVARCHAR(50)  = NULL

		CREATE TABLE #CouponResult39 (CouponValue DECIMAL(18,4), CouponCode NVARCHAR(50))

		INSERT INTO #CouponResult39 (CouponValue, CouponCode)
		EXEC dbo._ProcCoupon
			 @TranType      = 39,
			 @DBName        = @DBName,
			 @CustomerID    = @CustomerID,
			 @TotalPrice    = @Total,
			 @CurrencyToken = 'TL'

		SELECT TOP 1 @CouponDiscountValue = ISNULL(CouponValue, 0), @CouponCodeValue = ISNULL(CouponCode, 0)
		FROM #CouponResult39

		DROP TABLE #CouponResult39
	
		/* select @CouponDiscountValue */
		/* return */
		IF @CouponDiscountValue > 0
			SET @SQL4 += N'
			DECLARE @CouponDiscount    decimal(18,6) = ' + CAST(@CouponDiscountValue AS NVARCHAR(50)) + N'
			DECLARE @CouponCodeApplied nvarchar(50)  = N''' + REPLACE(ISNULL(@CouponCodeValue, N''), N'''', N'''''') + N'''
			DECLARE @CouponTaxRatio    decimal(18,6)

			/* KDV oranı: siparişteki en yüksek tutarlı ürün satırının oranı */
			SELECT TOP 1 @CouponTaxRatio = TaxRatio
			FROM OrderDetail (NOLOCK)
			WHERE OrderID = @LASTID AND ProductID > 0
			ORDER BY Price * Quantity DESC

			INSERT INTO OrderDetail
				(OrderID, ProductID, ProductNameWithNoCode, TaxRatio, Price, Quantity, FixedPurchaseCount,
				 ExchangePrice, ExchangePriceToChange, CurrencyID, CurrencyIDToChange,
				 PromotionID, VariationID, PriceChangeID, PriceValue, DepotID, Expiry)
			VALUES
				(@LASTID, -3,
				 N''Kupon İndirimi ('' + @CouponCodeApplied + N'')'',
				 ISNULL(@CouponTaxRatio, 0),
				 -1 * @CouponDiscount / (1 + ISNULL(@CouponTaxRatio, 0) / 100),  /* KDV dahil -CouponDiscount */
				 1, 1,
				 @Saleprice, @Saleprice, @CurrencyIDOrder, @CurrencyIDOrder,
				 0, 0, 0, 0, 0, 0)

			/* UPDATE [Order] SET CouponCode = @CouponCodeApplied, CouponValue = @CouponDiscount WHERE ID = @LASTID */

			/* SET @CouponValue = @CouponDiscount   - sonuçtaki CouponValue kolonunda API''ye döner */
		'
		END
	END

	/* Çağrı Depoya göre sipariş oluşturma kısmı. Kaldırdım. */
	/* IF @DepotID<>0 */
	/* BegIN */
	/* SET @SQL4+=' */
	/* if not exists (select top 1 ORderID from OrderDetail where OrderID= @LASTID ) */
	/* Begin */
	/* delete from [order] where ID= @LASTID */
	/* set @LASTID=-1 */
	/* End */
	/* ' */
	/* SET @SQL4+=' */
	/* else */
	/* Begin */
	/* / *Sipariş total fiyatı güncelliyor * / */
	/* EXEC '+@ShopproMain+'.dbo.[_FrontProcOrderyV3] @DBNAME = '''+@DBName+''',@CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''', @OrderID = @LASTID, @Trantype=141; */
	/* End */
	/* ' */
	/* ENd */
	/* Kemmarket için yapıldı. Fiyat teklifinde güncelleme yapıldığında yeni bir teklif oluşturuyor. Eski teklifte mevcut ürünleri tekrar içeriye aktarıyor. */
	IF ISNULL(@OrderID, 0) <> 0
	BEGIN
		SET @SQL4 += 
			' 
insert into orderdetail (ProductID,TaxRatio,Price,Quantity,CurrencyID,ProductVariationID,VariationID,OrderID,PriceChangeID,PriceValue,CurrencyIDToChange,ExchangePriceToChange,ExchangePrice,ProductNote,QuantityDelivered,Discount1,Discount2,Discount3,InvoiceClosed,Discount4,Discount5,Discount6,Expiry,LicenceKey,LicenceCount,ProductOptionIDS,AppRowID,[Close],Deliverydate,DepotCode,ProductNameWithNoCode,FixedPurchaseCount,PurchasePrice,PlatformAppRowID,Description1,Description,Discount7,Discount8,Discount9,Discount10,Discount11,Discount12,Discount13,Discount14,Discount15,TaxExceptionCode,PromotionID,ParentID,PaymentStartDate,PaymentPeriod,PaymentInstallmentCount,DepotID)
select ProductID,isnull(TaxRatio,0),Price,Quantity,CurrencyID,ProductVariationID,VariationID,@LASTID,PriceChangeID,PriceValue,CurrencyIDToChange,ExchangePriceToChange,ExchangePrice,ProductNote,QuantityDelivered,Discount1,Discount2,Discount3,InvoiceClosed,Discount4,Discount5,Discount6,Expiry,LicenceKey,LicenceCount,ProductOptionIDS,AppRowID,[Close],Deliverydate,DepotCode,ProductNameWithNoCode,FixedPurchaseCount,PurchasePrice,PlatformAppRowID,Description1,Description,Discount7,Discount8,Discount9,Discount10,Discount11,Discount12,Discount13,Discount14,Discount15,TaxExceptionCode,PromotionID,ParentID,PaymentStartDate,PaymentPeriod,PaymentInstallmentCount,DepotID from OrderDetail with (nolock)
	where OrderID=' 
			+ CAST(@OrderID AS NVARCHAR(250)) + '
	'
	END



	IF @CartType = 1
	BEGIN
		/* - teklifte cardetailde carttype gelmiyor Id göre sildim */
		SET @SQL4 += '	

	 DELETE FROM Cart WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



		IF @CartID IS NOT NULL
		BEGIN
			SET @SQL4 += ' AND  Cart.ID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
		END



		SET @SQL4 += '	 DELETE FROM CartDetail WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



		IF @CartID IS NOT NULL
		BEGIN
			SET @SQL4 += ' AND  CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
		END
	END



	SET @SQL4 += '
			IF OBJECT_ID(''tempdb..#PROVAORDER'') IS NOT NULL DROP TABLE #PROVAORDER
		    Declare @Response nvarchar(500)=''' + REPLACE(CAST(@Response AS NVARCHAR(50)), '''', '''''') + '''
			Declare @ResponseCode int=' + CAST(@ResponseCode AS NVARCHAR(50)) + 
		'
			DECLARE @BonusAmount1 float
			/*SELECT @BonusAmount1=isnull(BonusAmount,0) FROM BonusType WHERE active=1 and BonusTypeId=7 */

		/* Gernaz da order dolar ödeme tl o yüzden total dolar olamlı garanti çözüm oluyor. */
			DECLARE @Total float
			select @Total=(
			select 
			cast(sum(CAST(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Quantity* (1+OrderDetail.TaxRatio/100)*cast(OrderDetail.Price AS DECIMAL(18,3)) * (1-isnull(OrderDetail.Discount1,0)/100) * (1-isnull(OrderDetail.Discount2,0)/100)* (1-isnull(OrderDetail.Discount3,0)/100) * (1-isnull(OrderDetail.Discount4,0)/100) * (1-isnull(OrderDetail.Discount5,0)/100) * (1-isnull(OrderDetail.Discount6,0)/100) * (1-isnull(OrderDetail.Discount7,0)/100) 
			* (1-iif(Product.ProductID is null,0,isnull([Order].Discount1,0))/100) * (1-iif(Product.ProductID is null,0,isnull([Order].Discount2,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount3,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount4,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount5,0))/100) AS DECIMAL(18,2))) AS DECIMAL(18,2))

			AS SubTotalPrice
			FROM [order] (NOLOCK)	INNER JOIN OrderDetail (NOLOCK) ON [order].ID=OrderDetail.OrderID 
			LEFT JOIN Product ON OrderDetail.ProductID=Product.ProductID
			where OrderDetail.[OrderID]= @LASTID)


			UPDATE [Order]  set 
			Total=@Total			 WHERE ID= @LASTID;


			SELECT @ResponseCode as ResponseCode,@Response as Response, @LASTID as OrderID,@CouponValue as CouponValue ,@CouponChangeID as CouponChangeID,@BonusAmount1 as BonusAmount,@Code as OrderReferenceNo
		'



	/* sql cümleceiği uzun olduğu için tek sql de yazdıralamıyor */
	/* SELECT @SQLORDER2 */
	/* select @SQL1+@SQL2+@SQL3 */
	/* IF @DBName!='b2baksay' */
	/* begin */
	/* if @PaymentMethodID<>1 */
	/* SET @SQL4+=	' */
	/* use _TestShopproMain */
	/* exec _FrontProcOrder @DBName='+@DBName+',@Trantype=5,@CustomerID='''+cast(@CustomerID as nvarchar(500))+''',@PaymentMethodID=NULL,@OrderID=@lastID,@LanguageCode=N'''+cast(@LanguageCode as nvarchar(3))+''',@PriceBy=NULL,@BonusAmount=0,@CouponCode=N'''+cast(isnull(@CouponCode,0) as nvarchar(100))+''',@PriceInText=NULL,@OrderContract=NULL,@CartTime=N'''+cast(@CartTime as nvarchar(10))+''',@PaymentErrorMsg=NULL,@PromotionalDiscount=NULL,@StartDate=NULL,@EndDate=NULL,@DiscountOption=N'''+cast(@DiscountOption as nvarchar(50))+''',@PriceDecimal=N'''+cast(@PriceDecimal as nvarchar(10))+''',@DiscountTypeInvoice=N'''+cast(@DiscountTypeInvoice as nvarchar(50))+''',@InvoiceOrderID=NULL,@Total=NULL,@OrderStatusID=0,@OrderDetailID=NULL,@Quantity=NULL,@CartID=NULL,@CartTypee=1,@CartType=0,@OrderNote=NULL,@PosRatioPrice=NULL,@DepotID=0,@CompanyID=323,@CouponRatio=0,@ShippingPrice=0,@ShippingTaxRatio=NULL,@BillingAddressID=NULL,@DeliveryAddressID=NULL,@ShippingCompanyID=NULL,@UserAccountID=N''00000000-0000-0000-0000-000000000000'',@DeliveryDate=NULL,@PaymentMethodDiscount1=NULL,@AlwaysSendUserAccount=1,@SendDeliveryAddressIfDifferent=N''0'',@RegionID=NULL,@HasPromotion=NULL,@ProductSQLType=N'''+cast(@ProductSQLType as nvarchar(10))+''',@Container=NULL,@FilterExpiry=NULL */
	/* ' */
	/* end */
	EXEC (@SQLORDER + @SQLORDER2 + @SQL1 + @SQL20 + @SQL2 + @SQL3 + @SQL0 + @SQL4)

		/* select  (@SQLORDER + @SQLORDER2 + @SQL1 + @SQL20 + @SQL2 + @SQL3 + @SQL0 + @SQL4) */



	/* select (@SQLORDER+@SQLORDER2+@SQL1+ @SQL20+@SQL2+ @SQL3+ @SQL0 + @SQL4) */
	/* select @SQLORDER */
	/* select @SQLORDER2 */
	/* select @SQL1 */
	/* select @SQL20 */
	/* select @SQL2+@SQL3 + @SQL0 + @SQL4 */
	/* select (@SQLORDER+@SQLORDER2+@SQL1) */
	/* select (@SQL20+@SQL2+@SQL3) */
	/* select (@SQL0+@SQL4) */
	SET @SQL = ''



	RETURN /* trantpe 14 te gitmemsi için */
END



/* TRANTYPE 141 - Siparişin genel iskontolarını uygulayarak [Order].Total değerini yeniden hesaplar.
   NOT: OrderID'nin müşteriye ait olduğu kontrol edilmiyor (IDOR). */
IF @Trantype = 141
BEGIN
	SELECT @SQL = ' use ' + @DBNameQ + '
	declare @SumDiscount DECIMAL(18,2)
	declare @SumProductPrice DECIMAL(18,2)
	declare @SumPrice DECIMAL(18,2)
	declare @SumGeneralDiscount DECIMAL(18,2)
	declare  @TransferDiscountRate DECIMAL(18,2)
	declare @TransferDiscountPrice DECIMAL(18,2)
	set @TransferDiscountRate = ( select top 1 (TransferDiscountRate) from payment (NOLOCK) where OrderID =' + CAST(@OrderID AS NVARCHAR(10)) + 
		')
	select @SumProductPrice=SumProductPrice,@SumPrice=SumPrice,@SumGeneralDiscount=(SumPrice) * isnull(Discount1,0)/100 
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100)* isnull(Discount2,0)/100 
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100)* isnull(Discount3,0)/100  
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100) * (1-isnull(Discount3,0)/100)* isnull(Discount4,0)/100  
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100) * (1-isnull(Discount3,0)/100)*(1-isnull(Discount4,0)/100)* isnull(Discount5,0)/100
	, @TransferDiscountPrice=  (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100) * (1-isnull(Discount3,0)/100)*   (1-isnull(Discount4,0)/100)*   (1-isnull(Discount5,0)/100)* isnull(@TransferDiscountRate,0)/100
	from (
	select [Order].Discount1,[Order].Discount2,[Order].Discount3,[Order].Discount4,[Order].Discount5,
	sum(OrderDetail.Quantity*OrderDetail.Price* isnull(OrderDetail.Discount1,0)/100 + 
	+ orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Quantity*OrderDetail.Price * (1-isnull(OrderDetail.Discount1,0)/100)* isnull(OrderDetail.Discount2,0)/100 
	+ orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Quantity*OrderDetail.Price * (1-isnull(OrderDetail.Discount1,0)/100) * (1-isnull(OrderDetail.Discount2,0)/100)* isnull(OrderDetail.Discount3,0)/100  
	) as SumProductPrice,
	cast(sum (orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Quantity*OrderDetail.Price  )AS DECIMAL(18,2)) as SumPrice
	FROM [Order] (NOLOCK) INNER JOIN OrderDetail (NOLOCK) ON [Order].ID=OrderDetail.OrderID
	where OrderDetail.[OrderID] =' 
		+ CAST(@OrderID AS NVARCHAR(10)) + 
		'
	group by [Order].Discount1,[Order].Discount2,[Order].Discount3,[Order].Discount4,[Order].Discount5) as tbl

	Select @SumPrice=(SubTotalPrice-PromotionalDiscount-BonusAmount)+cast ((SubTotalPrice-PromotionalDiscount-BonusAmount)*   (TaxRatio/100) AS DECIMAL(18,2))   from (
	select  PromotionalDiscount,BonusAmount,
	case @SumPrice
	when 0 then  0 
	else cast (((SubTotalPrice)-((SubTotalPrice)/(@SumPrice-@SumProductPrice))*(@SumGeneralDiscount)) AS DECIMAL(18,2))
	End  as SubTotalPrice,TaxRatio 

	from (
	SELECT 
	cast(sum(CAST(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Quantity*cast(OrderDetail.Price AS DECIMAL(18,3)) * (1-isnull(OrderDetail.Discount1,0)/100) * (1-isnull(OrderDetail.Discount2,0)/100)* (1-isnull(OrderDetail.Discount3,0)/100) AS DECIMAL(18,2))) AS DECIMAL(18,2))
	AS SubTotalPrice,OrderDetail.TaxRatio,isnull([Order].PromotionalDiscount,0) as PromotionalDiscount,isnull([Order].BonusAmount,0) as BonusAmount
	FROM [order] (NOLOCK) INNER JOIN OrderDetail (NOLOCK) ON [order].ID=OrderDetail.OrderID INNER JOIN Currency (NOLOCK) ON OrderDetail.CurrencyID=Currency.CurrencyID INNER JOIN Product (NOLOCK) ON OrderDetail.ProductID=Product.ProductID
	WHERE [order].ID =' 
		+ CAST(@OrderID AS NVARCHAR(10)) + '
	group by OrderDetail.TaxRatio,PromotionalDiscount,BonusAmount
	) as tbl) as tbl2 
	UPDATE  [Order] SET [Order].Total=@SumPrice WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR(10)) + '
	'



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 20 - Sepetteki depo listesini döner (depo bazlı sipariş, ParameterAdmin bit 35); aksi halde tek satır DepotID=0. */
IF @Trantype = 20
BEGIN
	/* if @DBName='b2bAkteknikoto' */
	/* select @SQL = */
	/* ' use '+@DBName+ */
	/* önce -1 yoka trantype=140 ta total 0 ile günceleyebiliyor göndermeliyiz */
	/* ' */
	/* SELECT     -1 as DepotID */
	/* Union */
	/* SELECT     1 as DepotID */
	/* ' */
	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 35) = power(CONVERT(BIGINT, 2), 35)
		SELECT @SQL = ' use ' + @DBNameQ + '
SELECT        distinct   CartDetail.DepotID
FROM            CartDetail (NOLOCK) INNER JOIN
                         Product (NOLOCK) ON CartDetail.ProductID = Product.ProductID
						 where CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
'
	ELSE
		SELECT @SQL = ' use ' + @DBNameQ + '
SELECT        0 as DepotID
'



	/* select @SQL = */
	/* ' use '+@DBName+ */
	/* ' */
	/* SELECT        distinct   Product.DepotID */
	/* FROM            CartDetail INNER JOIN */
	/* Product ON CartDetail.ProductID = Product.ProductID */
	/* where CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' */
	/* ' */
	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 1 - ESKİ TİP SİPARİŞ OLUŞTURMA: Cart/CartDetail'den [Order] ve OrderDetail oluşturur, bonus satırlarını yazar, OrderID döner.
   NOT: Bu dalda USE yok; prosedürün bulunduğu veritabanında çalışır (@DBName kullanılmaz). Davranış korunmuştur. */
IF @Trantype = 1
BEGIN
	SELECT @SQL1 = ' DECLARE @LASTID INT 
		declare @OrderStatusID int
		if(' + CAST(@OrderStatusID AS NVARCHAR(10)) + ' <> 0)
	select	@OrderStatusID=' + CAST(@OrderStatusID AS NVARCHAR(10)) + '
	else
	select	@OrderStatusID=9

	IF NOT EXISTS(SELECT * FROM CartDetail (NOLOCK) WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''')
	BEGIN
		SELECT 0
	END
	ELSE
	BEGIN
			INSERT INTO [Order]
		(Total,DeliveryName,CurrencyID, CurrencyIDToChange, ExchangePrice, ExchangePriceToChange, 
		OrderNote,DeliveryDate,LicenceFormID, OrderDate, ShippingCompanyID, OrderStatusID, CustomerID,PaymentMethodID,
		DeliveryAddressID,BillingAddressID,DeliveryAddress,DeliveryCountryID,
		DeliveryCityID,DeliveryCountyID,BillingAddress,BillingCountryID,BillingCityID,BillingCountyID,
		ShippingPrice, ShippingTaxRatio,BillingName,PriceInText,TaxOffice,TaxNo,PhoneNumber,BillingDistrictID,DeliveryDistrictID,BonusAmount,OrderContract,Container)
		
		SELECT ' + CAST(@Total AS NVARCHAR(50)) + 
		'  ,isnull(DeliveryAddress.FirstName,'''') + '' '' + isnull(DeliveryAddress.LastName,''''),Currency.CurrencyID as CurrencyID,isnull(CurrencyToChange.CurrencyID,1) as CurrencyIDToChange,Currency.' + @PriceByQ + ' as ExchangePrice, isnull(CurrencyToChange.' + @PriceByQ + ',1) AS ExchangePriceToChange,  
		Cart.OrderNote,Cart.DeliveryDate,Cart.LicenceFormID, GETDATE(), Cart.ShippingCompanyID,  @OrderStatusID,Cart.CustomerID,  ' + CAST(@PaymentMethodID AS NVARCHAR) + 
		'AS PaymentMethodID,
		Cart.DeliveryAddressID, Cart.BillingAddressID, DeliveryAddress.Address + '' '' + isnull(DeliveryAddress.PostCode,'''')  AS DeliveryAddress, DeliveryAddress.CountryID AS DeliveryCountryID, 
		DeliveryAddress.CityID AS DeliveryCityID, DeliveryAddress.CountyID AS DeliveryCountyID, BillingAddress.Address + '' '' + isnull(BillingAddress.PostCode,'''')  AS BillingAddress, 
		BillingAddress.CountryID AS BillingCountryID, BillingAddress.CityID AS BillingCityID, BillingAddress.CountyID AS BillingCountyID, Cart.ShippingPrice, 
		Cart.ShippingTaxRatio,
		
		case isnull(BillingAddress.BillingName,'''')
		when '''' then  Customer.FirstName + '' '' + Customer.LastName
		else BillingAddress.BillingName
		End As BillingName,''' + REPLACE(@PriceInText, '''', '''''') + '''
	
		,BillingAddress.TaxOffice,BillingAddress.TaxNo,DeliveryAddress.PhoneNumber,BillingAddress.DistrictID,DeliveryAddress.DistrictID,  ' + CAST(@BonusAmount AS NVARCHAR) + ' as BonusAmount,  ''' + REPLACE(CAST(@OrderContract AS NVARCHAR(max)), '''', '''''') + ''' ,''' + REPLACE(CAST(@Container AS NVARCHAR(max)), '''', '''''') + ''' 
		
		FROM         Language (NOLOCK) INNER JOIN
		Currency AS CurrencyToChange (NOLOCK) ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) CROSS JOIN
		Currency (NOLOCK) INNER JOIN
		ShippingCompany (NOLOCK) ON Currency.CurrencyID = ShippingCompany.CurrencyID INNER JOIN
		Cart (NOLOCK) ON ShippingCompany.ID = Cart.ShippingCompanyID LEFT OUTER JOIN
		CustomerAddress AS DeliveryAddress (NOLOCK) ON Cart.DeliveryAddressID = DeliveryAddress.CustomerAddressID LEFT OUTER JOIN
		CustomerAddress AS BillingAddress (NOLOCK) ON Cart.BillingAddressID = BillingAddress.CustomerAddressID INNER JOIN 
		Customer (NOLOCK) ON Customer.CustomerID=Cart.CustomerID 
		WHERE Cart.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''AND Language.Code =''' + @LanguageCodeS + '''

		SET @LASTID=SCOPE_IDENTITY()'



	/* select (@SQL1) */
	SET @SQL2 = '  INSERT INTO OrderDetail(OrderID, ProductID, TaxRatio, Price, Quantity, ProductVariationID, VariationID,ExchangePrice,ExchangePriceToChange,CurrencyID,CurrencyIDToChange,PriceChangeID,PriceValue)
		SELECT distinct @LASTID, CartDetail.ProductID, Product.TaxRatio, CAST(Price.Price * ( 1- isnull(Customer.Discount,0)/100) as decimal(18,6)), CartDetail.Quantity,
		CartDetail.ProductVariationID, CartDetail.VariationID,Currency.' + @PriceByQ + ' as ExchangePrice, 
		isnull(CurrencyToChange.' + @PriceByQ + 
		',1) AS ExchangePriceToChange, Currency.CurrencyID,isnull(CurrencyToChange.CurrencyID,1) as CurrencyIDToChange,PriceDiscount.PriceChangeID,PriceDiscount.PriceValue
		From Cart (NOLOCK) INNER JOIN
		CartDetail (NOLOCK) ON Cart.CustomerID = CartDetail.CustomerID INNER JOIN
		Product (NOLOCK) ON CartDetail.ProductID = Product.ProductID INNER JOIN
		ProductVariation (NOLOCK) ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
		Price (NOLOCK) ON CartDetail.ProductVariationID = Price.ProductVariationID LEFT OUTER JOIN
		Price (NOLOCK) AS PriceDiscount ON Price.PriceID = PriceDiscount.PriceID AND GETDATE() BETWEEN ISNULL(PriceDiscount.PriceStartDate, ''01.01.2000'') AND ISNULL(PriceDiscount.PriceEndDate, ''01.01.2033'') INNER JOIN 
		Customer (NOLOCK) ON Cart.CustomerID = Customer.CustomerID AND Price.CustomerGroupID = Customer.CustomerGroupID INNER JOIN
		ProductLanguage (NOLOCK) ON Product.ProductID = ProductLanguage.ProductID INNER JOIN
		Language (NOLOCK) INNER JOIN
		Currency  AS CurrencyToChange (NOLOCK) ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) ON 
		ProductLanguage.LanguageCode = Language.Code INNER JOIN
		Currency (NOLOCK) ON Product.CurrencyID = Currency.CurrencyID '



	/* Tüm Sepeti Görür */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL2 += ' WHERE CartDetail.CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
	ELSE
		SET @SQL2 += ' WHERE CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '



	SET @SQL2 += ' AND ProductLanguage.LanguageCode = ''' + @LanguageCodeS + ''''



	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL2 += ' AND CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END



	/* tehlikeli tam o sırada süre dolabilir bunu kaldırıyoruz buradan */
	/* IF (ISNULL(@CartTime,0)=1) */
	/* SET @SQL2+=' AND CartDetail.ExpiryDate > GETDATE() ' */
	SELECT @SQL3 = ''



	DECLARE CursorFilter CURSOR
	FOR
	SELECT BonusDetailsId
		,OUT
	FROM @BonusTable



	OPEN CursorFilter



	FETCH NEXT
	FROM CursorFilter
	INTO @BonusDetailsId
		,@Out



	WHILE @@FETCH_STATUS = 0
	BEGIN
		SELECT @SQL3 += ' insert into BonusOrderDetails (BonusDetailsID,Out,OrderID) values(' + CAST(@BonusDetailsId AS NVARCHAR(100)) + ',' + CAST(@Out AS NVARCHAR(100)) + ',@LASTID)'



		FETCH NEXT
		FROM CursorFilter
		INTO @BonusDetailsId
			,@Out
	END



	CLOSE CursorFilter



	DEALLOCATE CursorFilter



	/* SELECT @SQL3+=	' */
	/* declare @BonusAmount1  float */
	/* declare @Duration1  datetime=null */
	/* Declare @ROWCOUNT1 INT,@BonusDetailsId1 INT */
	/* SELECT @ROWCOUNT1=@@ROWCOUNT */
	/* if @ROWCOUNT1 >0 */
	/* BEGIN */
	/* SELECT top 1 @Duration1=( */
	/* case isnull(BonusType.Duration,0) */
	/* when 0 then NULLIF ( ''1900-01-01 00:00:00.000'' , ''1900-01-01 00:00:00.000'' ) */
	/* else DATEADD(DAY,Duration,GETDATE()) */
	/* end ) */
	/* ,@BonusAmount1=BonusAmount FROM BonusType WHERE active=1  and BonusTypeId=7 */
	/* if not @BonusAmount1 is null */
	/* BEGIN */
	/* if @Duration1 is null */
	/* BEGIN */
	/* select top 1 @BonusDetailsId1=BonusDetailsId from BonusDetails where BonusTypeID=7 and CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and ExpiryDate is  null */
	/* if @BonusDetailsId1 is null */
	/* INSERT INTO BonusDetails(CustomerID,BonusAmount,BonusTypeID,ExpiryDate,Active) VALUES ('''+CAST(@CustomerID AS NVARCHAR(50))+''',@BonusAmount1,7,null,1) */
	/* else */
	/* update BonusDetails set BonusAmount=BonusAmount+@BonusAmount1,ExpiryDate=null where BonusDetailsId=@BonusDetailsId1 */
	/* END */
	/* ELSE */
	/* INSERT INTO BonusDetails(CustomerID,BonusAmount,BonusTypeID,ExpiryDate,Active) VALUES ('''+CAST(@CustomerID AS NVARCHAR(50))+''',@BonusAmount1,7,@Duration1,1) */
	/* END */
	/* END */
	/* ' */
	SET @SQL3 += ' 

SELECT @LASTID as OrderID
					END'



	EXEC (@SQL1 + @SQL2 + @SQL3)
		/* select (@SQL1 + @SQL2 + @SQL3 ) */
END



/* TRANTYPE 2 - Müşterinin/firmanın sipariş listesi (tarih, durum, kargo takip URL'i) ve teslim tarihli sipariş var mı bilgisi. */
IF @Trantype = 2
BEGIN
	SELECT @SQL = 'use ' + @DBNameQ + '
	SELECT isnull(Customer.CompanyName,Company.CompanyName) as CompanyName,isnull([Order].DeliveryDate,[Order].OrderDate) as DeliveryDate,
	[dbo].[FnShippingTrackUrl] (Shipping.ShippingID,[Order].ShippingNumber,Shipping.ShippingTrackUrl) as ShippingTrackUrl,
	[Order].ID,cast([Order].OrderDate as date) as OrderDate,  ShippingCompany.Name as ShippingCompany , [Order].ShippingNumber  ,
	PaymentMethodLanguage.Name AS PaymentMethodName, [Order].OrderReferenceNo,
	OrderStatusLanguage.Name AS OrderStatusName,[Order].OrderNote ,[Order].OrderStatusID,[Order].Description 
	FROM [Order] (NOLOCK) 
	
	LEFT JOIN Customer (NOLOCK)  ON [Order].CustomerID = Customer.CustomerID
	LEFT JOIN Company (NOLOCK)  ON [Customer].CompanyID = Company.CompanyID
	LEFT JOIN ShippingCompany (NOLOCK)  on  [order].ShippingCompanyID = ShippingCompany.ID 
	LEFT JOIN ' + @ShopproMain + 
		'.dbo.Shipping (NOLOCK)  on  [Shipping].ShippingID = ShippingCompany.ShippingID 
	LEFT JOIN PaymentMethodLanguage (NOLOCK)  ON [Order].PaymentMethodID=PaymentMethodLanguage.PaymentMethodID 
	AND PaymentMethodLanguage.LanguageCode=''' + @LanguageCodeS + '''
	INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID = OrderStatus.ID
	INNER JOIN OrderStatusLanguage (NOLOCK)  ON OrderStatus.ID=OrderStatusLanguage.OrderStatusID
	AND OrderStatusLanguage.LanguageCode=''' + @LanguageCodeS + '''
	WHERE 1=1   '



	SELECT @SQL += ' and isnull([Close],0)=0 '



	/* [Order].OrderStatusID not in (9,10,11,12,13,14) */
	IF isnull(@CompanyID, 0) <> 0
		SET @SQL += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	IF @EndDate IS NOT NULL
	BEGIN
		SET @SQL += ' AND convert(date, OrderDate , 103) BETWEEN convert(date,''' + CAST(convert(CHAR(10), @StartDate, 103) AS NVARCHAR) + ''', 103) AND convert(date,''' + CAST(convert(CHAR(10), @EndDate, 103) AS NVARCHAR) + ''', 103)'
	END



	IF @OrderStatusID = - 1 /* teklifler geliyor */
		SET @SQL += ' AND OrderStatus.ShowOrderStatusToUser=2'
	ELSE IF @OrderStatusID IS NULL /* siparişler geliyor */
		SET @SQL += ' AND OrderStatus.ShowOrderStatusToUser&4=4 '
	ELSE
		SET @SQL += ' AND [Order].OrderStatusID=' + CAST(@OrderStatusID AS NVARCHAR(10)) + ' '



	IF @ToDate IS NOT NULL
	BEGIN
		SET @SQL += ' AND CAST([Order].OrderDate as DATE)=GETDATE()'
	END



	SET @SQL += '
	ORDER BY [Order].OrderDate DESC'
	SET @SQL += ' 
	Select top 1 1 as IsDeliveryDate 
	FROM [Order] (NOLOCK) 
	WHERE not [Order].DeliveryDate  is null and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''  AND [Order].OrderStatusID  in (9,10,11,12,13,14)   '



	IF @EndDate IS NOT NULL
	BEGIN
		SET @SQL += ' AND convert(date, OrderDate , 103) BETWEEN convert(date,''' + CAST(convert(CHAR(10), @StartDate, 103) AS NVARCHAR) + ''', 103) AND convert(date,''' + CAST(convert(CHAR(10), @EndDate, 103) AS NVARCHAR) + ''', 103)'
	END



	IF @ToDate IS NOT NULL
	BEGIN
		SET @SQL += ' AND CAST([Order].OrderDate as DATE)=GETDATE()'
	END



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 222 - Sayfalı sipariş listesi (20'şer), toplam kayıt sayısı ve toplam tutar. IsSubDealerOrder=1 ise alt bayi siparişleri.
   NOT: IsSubDealerOrder=1 dalında "and A or (B)" parantezsiz; OR, önceki Close/Deleted filtrelerini devre dışı bırakır. Davranış korunmuştur. */
IF @Trantype = 222
BEGIN
	BEGIN
		IF @Page <> 0
		BEGIN
			IF @Page <> 1
			BEGIN
				SET @RowStartIndex = @RowEndIndex * @Page - 19
			END
		END



		SELECT @SQL = 'use ' + @DBNameQ + 
			'
	IF OBJECT_ID(''tempdb..#PROVA'') IS NOT NULL DROP TABLE #PROVA
	SELECT isnull(Customer.CompanyName,Company.CompanyName) as CompanyName,isnull([Order].DeliveryDate,[Order].OrderDate) as DeliveryDate,
	[dbo].[FnShippingTrackUrl] (Shipping.ShippingID,[Order].ShippingNumber,Shipping.ShippingTrackUrl) as ShippingTrackUrl,
	[Order].ID,[Order].OrderDate,  ShippingCompany.Name as ShippingCompany , [Order].ShippingNumber  ,
	PaymentMethodLanguage.Name AS PaymentMethodName, [Order].OrderReferenceNo,
	[Order].CompanyID,Customer.CustomerID,
	OrderStatusLanguage.Name AS OrderStatusName,[Order].OrderNote ,[Order].OrderStatusID,[Order].Description,[Order].Total into #Prova 
	FROM [Order] (NOLOCK) 
	
	LEFT JOIN Customer (NOLOCK)  ON [Order].CustomerID = Customer.CustomerID
	LEFT JOIN Company (NOLOCK)  ON [Customer].CompanyID = Company.CompanyID
	LEFT JOIN ShippingCompany (NOLOCK)  on  [order].ShippingCompanyID = ShippingCompany.ID 
	LEFT JOIN PaymentMethodLanguage (NOLOCK)  ON [Order].PaymentMethodID=PaymentMethodLanguage.PaymentMethodID 
	AND PaymentMethodLanguage.LanguageCode=''' 
			+ @LanguageCodeS + '''
	LEFT JOIN ' + @ShopproMain + '.dbo.Shipping (NOLOCK)  on  [Shipping].ShippingID = ShippingCompany.ShippingID 
	INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID = OrderStatus.ID
	LEFT JOIN OrderStatusLanguage (NOLOCK)  ON OrderStatus.ID=OrderStatusLanguage.OrderStatusID
	AND OrderStatusLanguage.LanguageCode=''' + @LanguageCodeS + '''
	WHERE 1=1 and ISNULL([Order].deleted,0)<>1   '



		SELECT @SQL += ' and isnull([Close],0)=0 '



		/* [Order].OrderStatusID not in (9,10,11,12,13,14) */
		IF isnull(@CompanyID, 0) <> 0
			IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
				SET @SQL += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ' or (Customer.CompanyID=' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(10)) + ' and Customer.CustomerRole=1 )'
			ELSE /* bayi siparişlerini getirir. ismail */
				SET @SQL += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
		ELSE
			SET @SQL += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



		IF @EndDate IS NOT NULL
		BEGIN
			SET @SQL += ' AND convert(date, OrderDate , 103) BETWEEN convert(date,''' + CAST(convert(CHAR(10), @StartDate, 103) AS NVARCHAR) + ''', 103) AND convert(date,''' + CAST(convert(CHAR(10), @EndDate, 103) AS NVARCHAR) + ''', 103)'
		END



		IF @OrderStatusID = - 1 /* teklifler geliyor */
			SET @SQL += ' AND OrderStatus.ShowOrderStatusToUser=2'
		ELSE IF @OrderStatusID IS NULL /* siparişler geliyor */
			IF @IsSubDealerOrder = 1 /* bayiler alt bayilerinin sipariş durumlarını ayarladıklarında OrderStatus.ShowOrderStatusToUser'a göre (iptal edildi, iade edildi vs.) olanları getirmiyordu, hepsi gelsin diye bu kontrol eklendi. ismail. 3.2.23 */
				SET @SQL += ''
			ELSE
				SET @SQL += ' AND OrderStatus.ShowOrderStatusToUser&4=4 '
		ELSE
			SET @SQL += ' AND [Order].OrderStatusID=' + CAST(@OrderStatusID AS NVARCHAR(10)) + ' '



		IF @ProductID IS NOT NULL
			SET @SQL += ' AND [Order].ID IN (select OrderID from orderdetail (NOLOCK)  where ProductID = ' + CAST(@ProductID AS NVARCHAR(10)) + ') '



		IF @ToDate IS NOT NULL
		BEGIN
			SET @SQL += ' AND CAST([Order].OrderDate as DATE)=GETDATE()'
		END



		SELECT @SQL += ' declare @Count int
	select @Count=@@ROWCOUNT
	'



		SET @SQL += 'select * from #Prova '
		SET @SQL += '
	ORDER BY #Prova.OrderDate DESC'



		IF @Page <> 0
			SELECT @SQL += '	OFFSET ' + CAST(@RowStartIndex AS NVARCHAR) + '-1 ROWS
		FETCH NEXT (' + CAST(@RowEndIndex AS NVARCHAR) + ') ROWS ONLY '



		SET @SQL += ' 
	Select top 1 1 as IsDeliveryDate 
	FROM [Order] (NOLOCK) 
	WHERE not [Order].DeliveryDate  is null and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''  AND [Order].OrderStatusID  in (9,10,11,12,13,14)   '



		IF @EndDate IS NOT NULL
		BEGIN
			SET @SQL += ' AND convert(date, OrderDate , 103) BETWEEN convert(date,''' + CAST(convert(CHAR(10), @StartDate, 103) AS NVARCHAR) + ''', 103) AND convert(date,''' + CAST(convert(CHAR(10), @EndDate, 103) AS NVARCHAR) + ''', 103)'
		END



		IF @ToDate IS NOT NULL
		BEGIN
			SET @SQL += ' AND CAST([Order].OrderDate as DATE)=GETDATE()'
		END



		SET @SQL += 'select @Count as Count,' + CAST(@RowEndIndex AS NVARCHAR) + ' as PageRowCount'
		SET @SQL += ' select SUM(total) total from #Prova '
		SET @SQL += '
IF OBJECT_ID(''tempdb..#PROVA'') IS NOT NULL DROP TABLE #PROVA'



		EXEC SP_EXECUTESQL @SQL
			/* select @SQL */
	END
END



/* TRANTYPE 4 - SİPARİŞ İPTALİ: stok rezervini (StockNumberBuffer) geri alır, siparişi ve satırlarını siler.
   NOT: Bu dalda USE yok; prosedürün veritabanında çalışır. OrderID sahipliği kontrol edilmiyor (IDOR). */
IF @Trantype = 4
BEGIN
	SELECT @SQL = '
	update ProductVariation
	set productvariation.StockNumberBuffer=
	case when (productvariation.StockNumberBuffer-OrderDetail.Quantity<=0)
	then 0
	else  productvariation.StockNumberBuffer-OrderDetail.Quantity
	end 
	FROM  [Order] (NOLOCK)  INNER JOIN
	OrderDetail (NOLOCK)  ON [Order].ID = OrderDetail.OrderID inner join 
	productvariation (NOLOCK)  on OrderDetail.ProductVariationID=productvariation.ProductVariationID
	where OrderDetail.OrderID=' + CAST(@OrderID AS NVARCHAR) + '

	/* iptal yaptığı için alışverişi tükendi varsa onu temizliyor */		
	update  ProductVariation 	set  StockNumber=1,StockNumberBuffer=0 	from  product (NOLOCK)  inner join
	(  select product.ProductID from product (NOLOCK)  	inner join Orderdetail (NOLOCK)  on product.ProductID =Orderdetail.ProductID
	inner join ProductVariation (NOLOCK)  on ProductVariation.ProductID=product.ProductID and ProductVariation.VariationID<>0 
	where Orderdetail.OrderID=' + CAST(@OrderID AS NVARCHAR) + 
		'   	group by  product.ProductID
	having sum(isnull(ProductVariation.StockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)) >0)
	as tbl1 on tbl1.ProductID=Product.ProductID inner join
	ProductVariation on ProductVariation.ProductID=Product.ProductID and ProductVariation.VariationID=0 
		
	DELETE FROM [Order]
	WHERE ID=' + CAST(@OrderID AS NVARCHAR) + '
	DELETE FROM OrderDetail
	WHERE OrderID=' + CAST(@OrderID AS NVARCHAR)



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 7 - KUPONLU SİPARİŞ OLUŞTURMA (eski): kupon geçerliyse değeriyle sipariş + satırlar oluşturur;
   geçersiz kuponda OrderID=-1 döner. Sonuç: OrderID, CouponValue, CouponChangeID, BonusAmount. */
IF @Trantype = 7 /* yeni totalcurrencyıd olan */
BEGIN
	SELECT @SQL1 = '
	
		declare @Code nvarchar(12)
EXEC ' + @ShopproMain + '.dbo.[_FrontProcGenerateId] @GenerateIDStarter = ''ESP'', @GenerateIDLength = ''10'',@GenerateIDCharacters=''0123456789'', @Code = @Code OUTPUT;  

	use ' + @DBNameQ + '
	 

declare @NoTax bit=0
declare @CustomerGroupDiscount float=0
declare @CustomerGroupID int=0
DECLARE @LASTID INT ,@CouponValue decimal(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')=0,@CouponChangeID int=0,@CouponValueTaxOut decimal(18,6)
declare @OrderStatusID int
if(' + CAST(@OrderStatusID AS NVARCHAR(10)) + ' <> 0)
	select	@OrderStatusID=' + CAST(@OrderStatusID AS NVARCHAR(10)) + '
	else
	select	@OrderStatusID=9
	
	IF NOT EXISTS(SELECT * FROM CartDetail (NOLOCK)  WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''')
	BEGIN
		SELECT 0 as OrderID,0 as CouponValue ,0  as CouponChangeID
	END
	ELSE
	BEGIN
if  ''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + 
		'''<>''''
	BEGIN
	
	SELECT      @CouponValueTaxOut=Coupon.CouponValue,@CouponValue=
	CASE [Coupon].CouponChangeID
		WHEN 1 THEN CAST ([Coupon].CouponValue   AS DECIMAL(18,2))  
		WHEN 2 THEN CAST(([Coupon].CouponValue * 1.2) AS DECIMAL(18,2))
		ELSE 0
 
	END
		,@CouponChangeID=Coupon.CouponChangeID
		FROM         CouponCode (NOLOCK)  INNER JOIN
					  Coupon (NOLOCK)  ON CouponCode.CouponID = Coupon.CouponID
		WHERE     (CouponCode.CouponCode = ''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + 
		''') AND (Coupon.Active = 1)
		and convert(char(11) , getdate() , 120) between Coupon.CouponStartDate and Coupon.CouponEndDate and isnull(CouponCode.usage,0)<Coupon.CouponMaxUsage
	IF  isnull(@CouponChangeID,0)=0
	BEGIN
		SELECT -1 as OrderID,0 as CouponValue ,0  as CouponChangeID
		RETURN
	END
END
END






	
		INSERT INTO [Order]
		(Total,Discount1,Discount2,OrderReferenceNo,CurrencyID, CurrencyIDToChange, ExchangePrice, ExchangePriceToChange, 
		OrderNote,DeliveryDate,LicenceFormID, OrderDate, ShippingCompanyID, OrderStatusID, CustomerID,PaymentMethodID,
		DeliveryAddressID,BillingAddressID,DeliveryAddress,DeliveryCountryID,
		DeliveryCityID,DeliveryCountyID,BillingAddress,BillingCountryID,BillingCityID,BillingCountyID,
		ShippingPrice, ShippingTaxRatio,BillingName,PriceInText,TaxOffice,TaxNo,PhoneNumber,BillingDistrictID,DeliveryDistrictID,BonusAmount,
		PromotionalDiscount,CouponCode,CouponChangeID,CouponValue,HasPromotion)
	
		SELECT  ' + CAST(
			@Total AS NVARCHAR(50)) + ',' + cast(@CustomerDiscount AS NVARCHAR(8)) + ',@CustomerGroupDiscount,@Code,Currency.CurrencyID as CurrencyID,isnull(CurrencyToChange.CurrencyID,1) as CurrencyIDToChange,Currency.' + @PriceByQ + ' as ExchangePrice, isnull(CurrencyToChange.' + @PriceByQ + ',1) AS ExchangePriceToChange,  
		Cart.OrderNote,Cart.DeliveryDate,Cart.LicenceFormID, GETDATE(), Cart.ShippingCompanyID, @OrderStatusID,Cart.CustomerID,  ' + CAST(@PaymentMethodID AS NVARCHAR) + 
		'AS PaymentMethodID,
		Cart.DeliveryAddressID, Cart.BillingAddressID, DeliveryAddress.Address AS DeliveryAddress, DeliveryAddress.CountryID AS DeliveryCountryID, 
		DeliveryAddress.CityID AS DeliveryCityID, DeliveryAddress.CountyID AS DeliveryCountyID, BillingAddress.Address AS BillingAddress, 
		BillingAddress.CountryID AS BillingCountryID, BillingAddress.CityID AS BillingCityID, BillingAddress.CountyID AS BillingCountyID, Cart.ShippingPrice, 
		Cart.ShippingTaxRatio,
		case isnull(BillingAddress.BillingName,'''')
		when '''' then  Customer.FirstName + '' '' + Customer.LastName
		else BillingAddress.BillingName
		End As BillingName,''' + REPLACE(@PriceInText, '''', '''''') + '''
		,BillingAddress.TaxOffice,BillingAddress.TaxNo,DeliveryAddress.PhoneNumber,BillingAddress.DistrictID,DeliveryAddress.DistrictID,  ' + CAST(@BonusAmount AS NVARCHAR) + ' as BonusAmount,  ' + CAST(@PromotionalDiscount AS NVARCHAR) + ' as PromotionalDiscount,''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + 
		''',@CouponChangeID,@CouponValueTaxOut,' + '' + CAST(@HasPromotion AS NVARCHAR(1))



	/* FROM         Language INNER JOIN */
	/* Currency AS CurrencyToChange ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) CROSS JOIN */
	/* Currency INNER JOIN */
	/* ShippingCompany ON Currency.CurrencyID = ShippingCompany.CurrencyID INNER JOIN */
	/* Cart ON ShippingCompany.ID = Cart.ShippingCompanyID LEFT OUTER JOIN */
	/* CustomerAddress AS DeliveryAddress ON Cart.DeliveryAddressID = DeliveryAddress.CustomerAddressID LEFT OUTER JOIN */
	/* CustomerAddress AS BillingAddress ON Cart.BillingAddressID = BillingAddress.CustomerAddressID INNER JOIN */
	/* Customer ON Customer.CustomerID=Cart.CustomerID */
	SET @SQL2 = ' 	
		FROM         Language (NOLOCK)  LEFT OUTER JOIN
		Currency AS CurrencyToChange (NOLOCK)  ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) CROSS JOIN
		Customer (NOLOCK)  INNER JOIN
		Cart (NOLOCK)  ON Customer.CustomerID = Cart.CustomerID LEFT OUTER JOIN
		Currency (NOLOCK)  RIGHT OUTER JOIN
		ShippingCompany (NOLOCK)  ON Currency.CurrencyID = ShippingCompany.CurrencyID ON 
		Cart.ShippingCompanyID = ShippingCompany.ID LEFT OUTER JOIN
		CustomerAddress AS DeliveryAddress (NOLOCK)  ON Cart.DeliveryAddressID = DeliveryAddress.CustomerAddressID LEFT OUTER JOIN
		CustomerAddress AS BillingAddress (NOLOCK)  ON Cart.BillingAddressID = BillingAddress.CustomerAddressID
		
		
		WHERE Cart.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''AND Language.Code =''' + @LanguageCodeS + 
		'''
		
		

		SET @LASTID=SCOPE_IDENTITY()
		
	 INSERT INTO OrderDetail(ProductNote,OrderID, ProductID, TaxRatio, Price, Quantity, ProductVariationID, VariationID,ExchangePrice,ExchangePriceToChange,CurrencyID,CurrencyIDToChange,PriceChangeID,PriceValue)
		SELECT distinct CartDetail.ProductNote,@LASTID, CartDetail.ProductID, iif(@NoTax=1,0,Product.TaxRatio) , '



	IF @DiscountType = 'P'
		SELECT @SQL2 += ' 
		case 
		when GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2033'') and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) Then
		CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))	
		else
		CAST(ISNULL(Price.Price,0)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		End As Price
		'
	ELSE
		SELECT @SQL2 += ' 
		case 
		when GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2033'')  Then
		CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))	

		else
			CAST(ISNULL(Price.Price,0)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		End As Price
		'



	SET @SQL2 += '

		, CartDetail.Quantity * iif(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iif(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))),
		CartDetail.ProductVariationID, CartDetail.VariationID,Currency.' + @PriceByQ + ' as ExchangePrice, 
		isnull(CurrencyToChange.' + @PriceByQ + ',Currency.' + @PriceByQ + 
		') AS ExchangePriceToChange, Currency.CurrencyID,isnull(CurrencyToChange.CurrencyID,Currency.CurrencyID) as CurrencyIDToChange,0 as PriceChangeID,0  as PriceValue
		From Cart (NOLOCK)  INNER JOIN
		CartDetail (NOLOCK)  ON Cart.CustomerID = CartDetail.CustomerID INNER JOIN
		Product (NOLOCK)  ON CartDetail.ProductID = Product.ProductID INNER JOIN
		ProductVariation (NOLOCK)  ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
		Price (NOLOCK)  ON CartDetail.ProductVariationID = Price.ProductVariationID  INNER JOIN 
		Customer (NOLOCK)  ON Cart.CustomerID = Customer.CustomerID AND Price.CustomerGroupID = Customer.CustomerGroupID INNER JOIN
		ProductLanguage (NOLOCK)  ON Product.ProductID = ProductLanguage.ProductID INNER JOIN
		Language (NOLOCK)  left JOIN
		Currency (NOLOCK)  AS CurrencyToChange ON Language.CartCurrencyID = CurrencyToChange.CurrencyID ON 
		ProductLanguage.LanguageCode = Language.Code INNER JOIN
		Currency (NOLOCK)  ON Product.CurrencyID = Currency.CurrencyID '



	/* Tüm Sepeti Görür */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL2 += ' WHERE CartDetail.CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
	ELSE
		SET @SQL2 += ' WHERE CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '



	SET @SQL2 += 'AND ProductLanguage.LanguageCode = ''' + @LanguageCodeS + ''''



	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL2 += ' AND CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END



	/* Bu bölüm sipariş verdiğinde renk beden tükenince o ürünü sıfırlıyoruz ki tükendi yazsın */
	/* SELECT @SQL3+=' */
	/* update  ProductVariation 	set  StockNumber=0 	from  product inner join */
	/* (select top 1 isnull(StockNumber-StockNumberBuffer,0) as  StockNumber,productvariation.productId  from  productvariation */
	/* inner join  cartdetail on productvariation.ProductID =cartdetail.ProductID and CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''  and productvariation.VariationID<>0 */
	/* where   isnull(StockNumber-StockNumberBuffer,0)>0 order by 1 desc) */
	/* as tbl1 on tbl1.ProductID=Product.ProductID and tbl1.StockNumber=0 inner join */
	/* ProductVariation on ProductVariation.ProductID=Product.ProductID and ProductVariation.VariationID=0 ' */
	/* SELECT @SQL3+=	' */
	/* declare @BonusAmount1  float */
	/* declare @Duration1  datetime=null */
	/* Declare @ROWCOUNT1 INT,@BonusDetailsId1 INT */
	/* SELECT @ROWCOUNT1=@@ROWCOUNT */
	/* if @ROWCOUNT1 >0 */
	/* BEGIN */
	/* SELECT top 1 @Duration1=( */
	/* case isnull(BonusType.Duration,0) */
	/* when 0 then NULLIF ( ''1900-01-01 00:00:00.000'' , ''1900-01-01 00:00:00.000'' ) */
	/* else DATEADD(DAY,Duration,GETDATE()) */
	/* end ) */
	/* ,@BonusAmount1=BonusAmount FROM BonusType WHERE active=1  and BonusTypeId=7 */
	/* if not @BonusAmount1 is null */
	/* BEGIN */
	/* if @Duration1 is null */
	/* BEGIN */
	/* select top 1 @BonusDetailsId1=BonusDetailsId from BonusDetails where BonusTypeID=7 and CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and ExpiryDate is  null */
	/* if @BonusDetailsId1 is null */
	/* INSERT INTO BonusDetails(CustomerID,BonusAmount,BonusTypeID,ExpiryDate,Active) VALUES ('''+CAST(@CustomerID AS NVARCHAR(50))+''',@BonusAmount1,7,null,1) */
	/* else */
	/* update BonusDetails set BonusAmount=BonusAmount+@BonusAmount1,ExpiryDate=null where BonusDetailsId=@BonusDetailsId1 */
	/* END */
	/* ELSE */
	/* INSERT INTO BonusDetails(CustomerID,BonusAmount,BonusTypeID,ExpiryDate,Active) VALUES ('''+CAST(@CustomerID AS NVARCHAR(50))+''',@BonusAmount1,7,@Duration1,1) */
	/* END */
	/* END */
	/* ' */
	SET @SQL3 = ''
	SET @SQL3 += ' 
/* Bonus Amount burada uygulanmıyor Panel taraında kargoya verildi yapıldığında uygulanıyor.Burası bilgilendirme amaçlı dönüyor. */
declare @BonusAmount1  float
		SELECT @BonusAmount1=isnull(BonusAmount,0) FROM BonusType (NOLOCK)  WHERE active=1  and BonusTypeId=7 
		SELECT @LASTID as OrderID,@CouponValue as CouponValue ,@CouponChangeID  as CouponChangeID,@BonusAmount1 as BonusAmount'



	EXEC (@SQL1 + @SQL2 + @SQL3)
		/* select @SQL1 + @SQL2 + @SQL3 */
END



/* TRANTYPE 5 - SİPARİŞ TAMAMLAMA: kupon kullanım sayısı artırılır, sipariş Completed=1 yapılır, stok rezerve edilir
   (ürün/varyasyon/depo bazlı), sepet silinir; ParameterAdmin bit 55 ise sipariş depolara bölünür, bit 56 ise döviz bölmesi yapılır;
   MemberCode varsa entegrasyon (HasExportOrder) bilgisi ve Lucene güncellemesi, ParameterOrderS bit 5 ise kupon 40 işlemi yapılır.
   NOT: Siparişin müşteriye ait olduğu kontrol edilmiyor (IDOR). */
IF @Trantype = 5
BEGIN
	IF @CartType = 1
	BEGIN
		SET @orderStatusID = 11
	END /* mustafa teklif oluştururken status
 değiştirmesin diye setlendi */



	/*
@ParameterAdmin gelmediği için burada setleniyor.

	if isnull(@ParameterAdmin,0)=0
		begin
			set @SQL ='use '+@DBName+';

			SELECT @ParameterAdmin = SettingValue 
				FROM GeneralSettings 
				WHERE SettingKey = ''ParameterAdmin'''

			EXEC sp_executesql @SQL,N'@ParameterAdmin BIGINT OUTPUT',@ParameterAdmin OUTPUT;
			set @SQL=''
		end
*/



	SELECT @SQL = 'USe ' + @DBNameQ + ';

	if  ''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + '''<>''''
	BEGIN
	update  CouponCode set Usage=isnull(Usage,0)+1 where CouponCode=''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + ''' 
	END

	'



	IF (isnull(@OrderStatusID, 1) <> 11)
		AND @CartType = 1 /* yalçın teklif ver ise onay bekliyora dönüşmesin diye yaptı. */
	BEGIN
		SELECT @SQL += ' UPDATE [Order]	SET Completed=1,OrderStatusID=1 WHERE ID=' + CAST(@OrderID AS NVARCHAR) + ' '
	END
	ELSE
	BEGIN
		SELECT @SQL += ' UPDATE [Order]	SET Completed=1 WHERE ID=' + CAST(@OrderID AS NVARCHAR) + ' '
	END



	SELECT @SQL += '		
		declare @OrderDetailID int
		select @OrderDetailID=ID from OrderDetail (NOLOCK)  where OrderID=' + CAST(@OrderID AS NVARCHAR(50)) + '
		'



	SELECT @SQL += 'UPDATE productvariation
	set StockNumberBuffer+=cartdetail.Quantity
	from ProductVariation (NOLOCK)  '



	/*Depoya göre sepete eklemede aynı productID den birden çok olduğu için sum yapmak gerekli*/
	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 35) = power(CONVERT(BIGINT, 2), 35)
		SET @SQL += 'inner join (select sum(cartdetail.Quantity) as Quantity,ProductVariationID,CustomerID,CompanyID,CartType,active  from cartdetail (NOLOCK)  group by ProductVariationID,CustomerID,CompanyID,CartType,active) as Cartdetail on ProductVariation.ProductVariationID =CartDetail.ProductVariationID'
	ELSE
		SET @SQL += 'inner join cartdetail on  ProductVariation.ProductVariationID=cartdetail.ProductVariationID'



	SET @SQL += '
	 INNER JOIN  Product On Product.ProductID = ProductVariation.ProductID and isnull(Product.Hasstock,0)<>2	'



	/* Maspar sipariş sonrası eğer admin ise tüm sepetin stok bilgisi güncellenmesi için */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SELECT @SQL += ' where cartdetail.CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + ''' '
	ELSE
		SELECT @SQL += ' where cartdetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '



	SELECT @SQL += '
			and isnull(CartDetail.Active,1)=1 
			and  isnull(CartType,0)=' + CAST(@CartType AS NVARCHAR(50)) + ' '

if @DBName like 'b4bersekablo'
	begin
		SELECT @SQL += ' and ' + CAST(isnull(@OrderStatusID, 1) AS NVARCHAR(50)) + ' in (0,1,2,11) '
	end
	else
	begin
		SELECT @SQL += ' and ' + CAST(isnull(@OrderStatusID, 1) AS NVARCHAR(50)) + ' in (0,1,2) '
	end
			


	



	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL += ' AND CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END



	/* Bu bölüm sipariş verdiğinde renk beden tükenince o ürünü sıfırlıyoruz ki tükendi yazsın */
	SET @SQL += 'update  Product 	set  StockNumber
		=  tbl1.StockNumber
		from  product (NOLOCK)  inner join
		( select distinct ProductVariation.ProductID,sum(isnull(ProductVariation.StockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)) as StockNumber  
		FROM Product (NOLOCK) 
		INNER JOIN ProductVariation (NOLOCK)  ON Product.ProductID=ProductVariation.ProductID and ProductVariation.VariationID<>0 and isnull(Product.Hasstock,0)<>2 
		inner join  CartDetail (NOLOCK)  on Product.ProductID =CartDetail.ProductID where '



	/* Maspar sipariş sonrası eğer admin ise tüm sepetin stok bilgisi güncellenmesi için */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL += ' CartDetail.CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + '''  '
	ELSE
		SET @SQL += ' CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''  '



	SET @SQL += ' and isnull(CartDetail.Active,1)=1 and Product.VariationID<>0
			'



	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL += ' and CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END


if @DBName like 'b4bersekablo'
	begin
		SET @SQL += '

		group by ProductVariation.ProductID 

		)
		as tbl1 on tbl1.ProductID=Product.ProductID 

		update  Product 	set  StockNumber
		= productvariation.stocknumber , UpdateLucene=1
		FROM  Product(NOLOCK)
		INNER JOIN (
		SELECT productID
			,sum(productvariation.stocknumber) - sum(productvariation.stocknumberbuffer) stocknumber
		FROM ProductVariation(NOLOCK)
		GROUP BY productID
		)ProductVariation ON Product.ProductID = ProductVariation.ProductID
		and isnull(Product.Hasstock,0)<>2 
		inner join  CartDetail (NOLOCK)  on Product.ProductID =CartDetail.ProductID where '



		/* Maspar sipariş sonrası eğer admin ise tüm sepetin stok bilgisi güncellenmesi için */
		IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
			SET @SQL += ' CartDetail.CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + ''' '
		ELSE
			SET @SQL += ' CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '
		
		SET @SQL += '
			and isnull(CartDetail.Active,1)=1
			'
	end
	else
	begin
		SET @SQL += '

		group by ProductVariation.ProductID 

		)
		as tbl1 on tbl1.ProductID=Product.ProductID 

		update  Product 	set  StockNumber
		= ProductVariation.StockNumber-ProductVariation.StockNumberBuffer , UpdateLucene=1
		FROM Product (NOLOCK) 
		INNER JOIN ProductVariation (NOLOCK)  ON Product.ProductID=ProductVariation.ProductID
		and ProductVariation.VariationID=0  and isnull(Product.Hasstock,0)<>2 
		inner join  CartDetail (NOLOCK)  on Product.ProductID =CartDetail.ProductID where '



	/* Maspar sipariş sonrası eğer admin ise tüm sepetin stok bilgisi güncellenmesi için */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL += ' CartDetail.CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + ''' '
	ELSE
		SET @SQL += ' CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '
		
	SET @SQL += '
		and isnull(Product.VariationID,0)=0 and isnull(CartDetail.Active,1)=1
		'

	end
		
	




	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL += ' and CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END



	SET @SQL += '
	if exists (select top 1 * from stock (NOLOCK) )
	Begin
		DECLARE @DepotID int 
		DECLARE @StockNumber float
		DECLARE @Quantity float
		Declare @ProductVariationID int
		DECLARE @TempQuantity float
		declare @DepotIDCart int

		DECLARE CursorMain CURSOR FOR 
				
		SELECT       distinct  Cartdetail.ProductVariationID,Cartdetail.Quantity,DepotID
		FROM Cartdetail (NOLOCK) 
		where  '



	/* Maspar sipariş sonrası eğer admin ise tüm sepetin stok bilgisi güncellenmesi için depo bazlı */
	IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
		SET @SQL += ' Cartdetail.CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + ''' '
	ELSE
		SET @SQL += ' Cartdetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '



	SET @SQL += '
		and isnull(CartDetail.Active,1)=1 and isnull(CartType,0)=' + CAST(@CartType AS NVARCHAR(50)) + 
		'
			
		OPEN CursorMain 
		FETCH NEXT FROM CursorMain INTO @ProductVariationID,@Quantity,@DepotIDCart
		WHILE @@FETCH_STATUS =0 
		BEGIN
		
		DECLARE CursorDepot CURSOR FOR 
		SELECT     Stock.DepotID,  isnull(Stock.StockNumber,0)- isnull(Stock.StockNumberBuffer,0) as StockNumber
		FROM Stock  (NOLOCK)  INNER JOIN
		Depot  (NOLOCK)  ON Stock.DepotID = Depot.DepotID
		where Stock.ProductVariationID=@ProductVariationID
		and isnull(Depot.active,1)=1 
		and Stock.DepotID=	case when ISNULL(@DepotIDCart,0)=0 then Depot.DepotID
		else
		@DepotIDCart
		end
			AND EXISTS (
			SELECT 1
			FROM product
			WHERE isnull(Product.Hasstock, 0) <> 2
				AND product.productID = Stock.ProductID
			)	
		'

IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 22) = power(CONVERT(BIGINT, 2), 22)
BEGIN
	SET @SQL += ' AND NOT EXISTS (
		SELECT 1
		FROM Customer C
		INNER JOIN CompanyBrand CB ON C.CompanyID = CB.CompanyID
			AND C.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' 
		WHERE CB.DepotID = Depot.DepotID
		) '
END

	SET @SQL += '



		/*AND isnull(Depot.Main,1) = CASE 
		WHEN ISNULL(0, 0) = 0
			THEN 1

		ELSE isnull(Depot.Main,1)
		END*/
		order by isnull(Stock.StockNumber,0)- isnull(Stock.StockNumberBuffer,0) desc
		OPEN CursorDepot 
		FETCH NEXT FROM CursorDepot INTO @DepotID,@StockNumber
		set @TempQuantity=@quantity
		WHILE @@FETCH_STATUS =0 
			BEGIN 
			
			if @TempQuantity>=@StockNumber
				Begin
				set @TempQuantity=@TempQuantity-@StockNumber
				update Stock set StockNumberBuffer=Isnull(StockNumberBuffer,0)+@StockNumber where DepotID=@DepotID and ProductVariationID=@ProductVariationID and  ' 
		+ CAST(isnull(@OrderStatusID, 1) AS NVARCHAR(50)) + ' in (0,1,2)
	AND EXISTS (
			SELECT 1
			FROM product
			WHERE isnull(Product.Hasstock, 0) <> 2
				AND product.productID = Stock.ProductID
			)	

					Insert into OrderdetailStock values (@ProductVariationID,@DepotID,@StockNumber,' + CAST(@OrderID AS NVARCHAR(50)) + ')
				End
			else
				Begin
				update Stock set StockNumberBuffer=Isnull(StockNumberBuffer,0)+@TempQuantity where DepotID=@DepotID and ProductVariationID=@ProductVariationID and  ' + CAST(isnull(@OrderStatusID, 1) AS NVARCHAR(50)) + ' in (0,1,2)
					and exists (
					select 1 from product where  isnull(Product.Hasstock, 0) <> 2 and product.productID = Stock.ProductID
					)
					Insert into OrderdetailStock values  (@ProductVariationID,@DepotID,@TempQuantity,' + CAST(@OrderID AS NVARCHAR(50)) + ')
				set @TempQuantity=0
				End '



	/*mustafa update orderdetail buraya yazılacak*/
	IF @DBName = 'b2bgenix' /* parametre konulacak */
	BEGIN
		SET @SQL += ' 
				update orderdetail set depotID = @DepotID
				from
					orderdetail (NOLOCK) 
				where productvariationID = @productVariationID and OrderID = ' + CAST(@OrderID AS NVARCHAR(50)) + ''
	END



	SET @SQL += ' 
			if @TempQuantity=0
				break

			FETCH NEXT FROM CursorDepot INTO @DepotID,@StockNumber
			END 
			CLOSE CursorDepot 
			DEALLOCATE CursorDepot

		FETCH NEXT FROM CursorMain INTO @ProductVariationID,@Quantity,@DepotIDCart
		END 
		CLOSE CursorMain 
		DEALLOCATE CursorMain
End
'



	SELECT @SQL1 = ''



	IF @OrderStatusID <> 10
	BEGIN
		IF @DepotID = 0
		BEGIN
			/* isnull(CartType,0)=0 İsmail Bey'in göndereceği carttype a göre silme yapıldı. Teklif tamamlandığında tüm sepet siliiyordu. Bu sayede teklif yada sepet ayrımı yapıldı. */
			SET @SQL1 += 'USe ' + @DBNameQ + ';'
			SET @SQL1 += '	 DELETE FROM Cart WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' and isnull(CartType,0)=''' + CAST(isnull(@CartType, 0) AS NVARCHAR(50)) + ''''



			IF @CartID IS NOT NULL
			BEGIN
				SET @SQL1 += ' AND  Cart.ID=' + CAST(@CartID AS NVARCHAR(50)) + ' 
			'
			END
		END



		/* Dep mantığına göre düşüyor */
		SET @SQL1 += 'USe ' + @DBNameQ + ';'
		SET @SQL1 += '		DELETE FROM CartDetail WHERE isnull(CartDetail.Active,1)=1 AND  CartDetail.CartType=' + CAST(ISNULL(@CartType, 0) AS NVARCHAR(50)) + '  and '



		/* Maspar sipariş sonrası eğer admin ise tüm sepetin silinmesi için */
		IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
			SET @SQL1 += 'CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + ''' '
		ELSE
			SET @SQL1 += 'CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '



		SET @SQL1 += 'and isnull(CartType,0)=''' + CAST(isnull(@CartType, 0) AS NVARCHAR(50)) + ''''



		IF @DepotID <> 0
		BEGIN
			SET @SQL1 += ' AND CartDetail.ProductID in (SELECT        distinct   Product.ProductID
FROM            CartDetail (NOLOCK)  INNER JOIN
                         Product (NOLOCK)  ON CartDetail.ProductID = Product.ProductID
						 where Product.DepotID=' + CAST(@DepotID AS NVARCHAR(50)) + ' and '



			/* Maspar sipariş sonrası eğer admin ise tüm sepetin silinmesi için */
			IF @ParameterCustomer & POWER(2, 8) = POWER(2, 8)
				SET @SQL1 += 'CartDetail.CompanyID=''' + CAST(isnull(@CompanyID, 0) AS NVARCHAR(50)) + ''')'
			ELSE
				SET @SQL1 += 'CartDetail.CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''')'
		END
	END



	SELECT @SQL3 = ''



	/* DECLARE CursorFilter CURSOR FOR */
	/* SELECT BonusDetailsId,Out FROM @BonusTable */
	/* OPEN CursorFilter */
	/* FETCH NEXT FROM CursorFilter INTO @BonusDetailsId,@Out */
	/* WHILE @@FETCH_STATUS =0 */
	/* BEGIN */
	/* SELECT @SQL3+=' insert into BonusOrderDetails (BonusDetailsID,Out,OrderID) values('+CAST(@BonusDetailsId AS NVARCHAR(100))+','+CAST(@Out AS NVARCHAR(100))+','+CAST(@OrderID AS NVARCHAR)+')' */
	/* FETCH NEXT FROM CursorFilter INTO @BonusDetailsId,@Out */
	/* END */
	/* CLOSE CursorFilter */
	/* DEALLOCATE CursorFilter */
	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SELECT @SQL3 += '
Declare @DeleteOldOrder bit=1,@NewOrderID int,@OrderID  int=' + CAST(@OrderID AS NVARCHAR(50)) + '

DECLARE CursorMain CURSOR FOR 
				
SELECT       distinct  stock.DepotID FROM OrderDetail  (NOLOCK) 
Inner Join stock (NOLOCK)  on stock.ProductID=OrderDetail.ProductID 
where Orderdetail.OrderID=@OrderID and stock.DepotID =OrderDetail.DepotID
OPEN CursorMain 
FETCH NEXT FROM CursorMain INTO @DepotID
WHILE @@FETCH_STATUS =0 
BEGIN

If @@CURSOR_ROWS =1  /* demekki tek depo geldi iki adet sipariş ekleme*/
BEGIN'






		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
		BEGIN
			SELECT @SQL3 += ' Update [Order] set OrderReferenceNo=OrderReferenceNo + ''-'' + CAST(@DepotID as nvarchar) where ID=@OrderID  '
		END



		SELECT @SQL3 += 
			'Update Orderdetail set DepotID=@DepotID where Orderdetail.OrderID=@OrderID  
set @DeleteOldOrder=0
   BREAK;
END

insert [order] ( CustomerID, PaymentMethodID, OrderStatusID, OrderReferenceNo, BillingAddress, BillingCountryID, BillingCityID, BillingCountyID, DeliveryAddress, DeliveryCountryID, DeliveryCityID, 
                         DeliveryCountyID, GiftWrap, ShippingCompanyID, ShippingNumber, IPAddress, CurrencyInfo, OrderDate, UpdateDate, CreateDate, CurrencyID, BillingAddressID, DeliveryAddressID, 
                         StaffComments, ShippingPrice, ShippingCost, ShippingTaxRatio, TransferDiscountRate, Completed, PriceBy, ExchangePrice, OrderNote, CurrencyIDToChange, 
                         ExchangePriceToChange, Transfer, TCCitizenNo, TaxOffice, TaxNo, PhoneNumber, TotalInText, PriceInText, BillingName, BillngName, Transfered, DeliveryDistrictID, BillingDistrictID, 
                         BonusDetailsId, BonusAmount, CouponValue, CouponChangeID, CouponCode, OrderContract, PaymentErrorMsg, PromotionalDiscount, DeliveryName, ExpiryPeriod, ExpiryDate, FilePath, 
                         Discount1, Discount2, Discount3, Discount4, Discount5, InvoiceClosed, Total, TotalCurrencyID, DeliveryDate, LicenceFormID, ShippingManagementID, AppRowID, Description, WayBillNo, 
                         BookID, ValidityPeriod, ParrentID, ProposalName, OrderType, UseGift, RevisionNo, [Close], UserAccountID, CartID, DeliveryAddressFirstName, DeliveryAddressLastName, 
                         ExchangePriceOrder, CurrencyIDOrder, CompanyID, PlatformID, PlatformAppRowID, SubscriptionFlag, Period, InvoiceID, DeliveryAddressAppRowID, AddressCode, 
                         DeliveryAddressCompanyName, ErpID, EInvoiceType, EArchivePaymentType, EInvoiceNo, EInvoiceGuid, EInvoiceStatus, EArchiveWebShop, EArchiveSalesMethod, EArchivePostMethod, 
                         EArchivePostDate, EArchivePaymentDate, PaymentAgent, StartDate, EndDate, HasPromotion, BillingAddressAppRowID, Container, OrderByUserAccount, CartType,OldOrderID,InvoiceOrderReferenceNo)SELECT   CustomerID, PaymentMethodID, OrderStatusID,'







		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
		BEGIN
			SELECT @SQL3 += 'OrderReferenceNo + ''-'' + CAST(@DepotID as nvarchar),'
		END



		SELECT @SQL3 += 
			' BillingAddress, BillingCountryID, BillingCityID, BillingCountyID, DeliveryAddress, DeliveryCountryID, DeliveryCityID, DeliveryCountyID, GiftWrap, ShippingCompanyID, ShippingNumber, IPAddress, CurrencyInfo, OrderDate, UpdateDate, CreateDate, CurrencyID, BillingAddressID, DeliveryAddressID, 
                         StaffComments, ShippingPrice, ShippingCost, ShippingTaxRatio, TransferDiscountRate, Completed, PriceBy, ExchangePrice, OrderNote, CurrencyIDToChange, 
                         ExchangePriceToChange, Transfer, TCCitizenNo, TaxOffice, TaxNo, PhoneNumber, TotalInText, PriceInText, BillingName, BillngName, Transfered, DeliveryDistrictID, BillingDistrictID, 
                         BonusDetailsId, BonusAmount, CouponValue, CouponChangeID, CouponCode, OrderContract, PaymentErrorMsg, PromotionalDiscount, DeliveryName, ExpiryPeriod, ExpiryDate, FilePath, 
                         Discount1, Discount2, Discount3, Discount4, Discount5, InvoiceClosed, Total, TotalCurrencyID, DeliveryDate, LicenceFormID, ShippingManagementID, AppRowID, Description, WayBillNo, 
                         BookID, ValidityPeriod, ParrentID, ProposalName, OrderType, UseGift, RevisionNo, [Close], UserAccountID, CartID, DeliveryAddressFirstName, DeliveryAddressLastName, 
                         ExchangePriceOrder, CurrencyIDOrder, CompanyID, PlatformID, PlatformAppRowID, SubscriptionFlag, Period, InvoiceID, DeliveryAddressAppRowID, AddressCode, 
                         DeliveryAddressCompanyName, ErpID, EInvoiceType, EArchivePaymentType, EInvoiceNo, EInvoiceGuid, EInvoiceStatus, EArchiveWebShop, EArchiveSalesMethod, EArchivePostMethod, 
                         EArchivePostDate, EArchivePaymentDate, PaymentAgent, StartDate, EndDate, HasPromotion, BillingAddressAppRowID, Container, OrderByUserAccount, CartType,'



		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
		BEGIN
			SELECT @SQL3 += '  @OrderID, '
		END






		SELECT @SQL3 += 'InvoiceOrderReferenceNo
FROM         [Order] (NOLOCK)  where ID=@OrderID


set @NewOrderID= SCOPE_IDENTITY();
		 '



		SELECT @SQL3 += 
			'

insert Orderdetail (ProductID, TaxRatio, Price, Quantity, CurrencyID, ProductVariationID, VariationID, OrderID, PriceChangeID, PriceValue, CurrencyIDToChange, ExchangePriceToChange, 
                         ExchangePrice, ProductNote, QuantityDelivered, Discount1, Discount2, Discount3, InvoiceClosed, Discount4, Discount5, Discount6, Expiry, LicenceKey, LicenceCount, ProductOptionIDS, 
                         AppRowID, [Close], Deliverydate, DepotCode, ProductNameWithNoCode, FixedPurchaseCount, PurchasePrice, PlatformAppRowID, Description1, Description, Discount7, Discount8, 
                         Discount9, Discount10, Discount11, Discount12, Discount13, Discount14, Discount15, TaxExceptionCode, PromotionID, ParentID, PaymentStartDate, PaymentPeriod, 
                         PaymentInstallmentCount, DepotID, PriceCode)
SELECT    OrderDetail.ProductID, TaxRatio, Price, Quantity, CurrencyID, OrderDetail.ProductVariationID, VariationID, @NewOrderID, PriceChangeID, PriceValue, CurrencyIDToChange, ExchangePriceToChange, 
                         ExchangePrice, ProductNote, QuantityDelivered, Discount1, Discount2, Discount3, InvoiceClosed, Discount4, Discount5, Discount6, Expiry, LicenceKey, LicenceCount, ProductOptionIDS, 
                         Null as AppRowID, [Close], Deliverydate, DepotCode, ProductNameWithNoCode, FixedPurchaseCount, OrderDetail.PurchasePrice, PlatformAppRowID, Description1, Description, Discount7, Discount8, 
                         Discount9, Discount10, Discount11, Discount12, Discount13, Discount14, Discount15, TaxExceptionCode, PromotionID, ParentID, PaymentStartDate, PaymentPeriod, 
                         PaymentInstallmentCount, stock.DepotID, PriceCode
FROM         OrderDetail (NOLOCK) 
Inner Join stock (NOLOCK)  on stock.ProductID=OrderDetail.ProductID and stock.depotID=@DepotID
where Orderdetail.OrderID=@OrderID   and OrderDetail.depotID=@DepotID
		 '



		SELECT @SQL3 += '



update OrderdetailStock
set OrderID=@NewOrderID
where OrderID=' + CAST(@OrderID AS NVARCHAR(50)) + ' and DepotID=@DepotID


'



		SELECT @SQL3 += 
			'
Update [Order] set Total=
isnull((SELECT
				ISNULL(SUM(CAST(((Price)*(1+(OrderDetail.TaxRatio)/100) * (Quantity - ISNULL(QuantityDelivered, 0))) * (1 - iif(ISNULL(OrderDetail.Discount1, 0) = 0, 0, ISNULL(OrderDetail.Discount1, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount2, 0) = 0, 0, ISNULL(OrderDetail.Discount2, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount3, 0) = 0, 0, ISNULL(OrderDetail.Discount3, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount4, 0) = 0, 0, ISNULL(OrderDetail.Discount4, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount5, 0) = 0, 0, ISNULL(OrderDetail.Discount5, 0)) / 100) * (1 - iif(ISNULL(OrderDetail.Discount6, 0) = 0, 0, ISNULL(OrderDetail.Discount6, 0)) / 100) * (1 - iif(ISNULL([Order].Discount1, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))) / 100) * (1 - iif(ISNULL([Order].Discount2, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))) / 100) * (1 - iif(ISNULL([Order].Discount3, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))) / 100) * (1 - iif(ISNULL([Order].Discount4, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))) / 100) * (1 - iif(ISNULL([Order].Discount5, 0) = 0, 0, iif(OrderDetail.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))) / 100) AS decimal(18, 2))),0)
			  FROM orderdetail (NOLOCK) 
			  INNER JOIN [Order] (NOLOCK) 
				ON [Order].ID = OrderDetail.OrderID
				 WHERE [Order].ID =@NewOrderID
				),0) 
				where [Order].ID =@NewOrderID


	FETCH NEXT FROM CursorMain INTO @DepotID
		END 
		CLOSE CursorMain 
		DEALLOCATE CursorMain
			 '



		SELECT @SQL3 += '	

If  @DeleteOldOrder=1
	Begin
	delete [orderdetail] where  OrderID =@OrderID
	delete [order] where  [Order].ID =@OrderID

	End

'
	END


	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 56) = power(CONVERT(BIGINT, 2), 56) /* or @DBName = 'b2bemooptik' / * geçici sabit, ileride parametreye bağlanacak * / */
BEGIN
    SET @SQL3 += '
    EXEC _ShopproMain.[dbo]._FrontProcOrderCurrencySplit @DBName=''' + @DBNameS + ''', @OrderID=''' + CAST(@OrderID AS NVARCHAR(50)) + ''''
END

	if(isnull(@MemberCode,'')<>'')
	begin
	/*ferit, hata olursa alttaki ifi komple kaldirin*/
	begin
	IF (
        EXISTS (
            SELECT TOP 1 1
            FROM _TestShopproMainAdmin.dbo.MemberDatabaseInfo
            WHERE TransferType = 1
              AND MemberCode = @MemberCode
        )
        OR
        EXISTS (
            SELECT TOP 1 1
            FROM _TestShopproMainAdmin.dbo.MemberApiInfo
            WHERE TransferType = 1
              AND MemberCode = @MemberCode
        )
    )
    AND EXISTS (
        SELECT TOP 1 1
        FROM _TestShopproMainAdmin.dbo.MemberIntegrationInfo
        WHERE MemberCode = @MemberCode and OrderApprovedStatus=1
    )
	begin
	SELECT @SQL3 += '; SELECT 1 AS HasExportOrder'
	end
	else
	begin
	SELECT @SQL3 += '; SELECT 0 AS HasExportOrder'
	end
	end
	end
	else
	begin
	SELECT @SQL3 += '; select top 0 0 as ProductID,0 as  StockNumberSort '
	end

	/* KUPON KULLANIMINI ARTIR (TranType 40) VE KUPON TABLOSUNU TEMİZLE */
	IF @ParameterOrders & power(2,5) = power(2,5) /* and (@DBName = 'work1' or @DBName = 'b2bhepcazip' or @DBName = 'b2bzeno') */
	BEGIN
	DECLARE @CouponCustomerIDStr NVARCHAR(100) = REPLACE(CAST(@CustomerID AS NVARCHAR(50)), N'''', N''''''),
			@CouponDBNameStr     NVARCHAR(260) = REPLACE(@DBName, N'''', N''''''),
			@CouponCompanyIDStr  NVARCHAR(20)  = ISNULL(CAST(@CompanyID AS NVARCHAR(20)), N'NULL');

	SET @SQL3 += N'
		IF EXISTS (SELECT 1 FROM CartCoupon (NOLOCK)
			   WHERE CustomerID = N''' + @CouponCustomerIDStr + N'''
				 AND ISNULL(CouponCode, N'''') <> N'''')
		BEGIN
			DECLARE @CouponUsage TABLE (Result NVARCHAR(20), Error NVARCHAR(200), CouponCode NVARCHAR(50),
										IsPerCompany BIT, CompanyID INT, Usage INT,
										CouponMaxUsage INT, RemainingUsage INT);
			DECLARE @CouponUsageError NVARCHAR(200);

			/* Kupon kullanımını düşür (standart: CouponCode.Usage, firma bazlı: CouponCodeCompany.Usage) */
			INSERT INTO @CouponUsage (Result, Error, CouponCode, IsPerCompany, CompanyID, Usage, CouponMaxUsage, RemainingUsage)
			EXEC [_ShopProMain].dbo._ProcCoupon
				 @TranType   = 40,
				 @DBName     = N''' + @CouponDBNameStr + N''',
				 @CustomerID = N''' + @CouponCustomerIDStr + N''',
				 @CompanyID  = ' + @CouponCompanyIDStr + N';

			SELECT TOP 1 @CouponUsageError = Error FROM @CouponUsage;

			/* Limit dolmuşsa siparişi durdur */
			IF @CouponUsageError IS NOT NULL
				THROW 50040, @CouponUsageError, 1;

			DELETE FROM CartCoupon
			WHERE CustomerID = N''' + @CouponCustomerIDStr + N''';
		END
	'
	END

if(isnull(@MemberCode,'')<>'')
begin
EXEC	_TestShopproMainAdmin.dbo._AdminProcLucene
		@Trantype = 1,
		@DBName = @DBName,
		@MemberCode = @MemberCode,
		@WebSite = @WebSite,
		@Type = N'2'

end
	EXEC (@SQL + @SQL1 + @SQL3)
		/* select (@SQL+@SQL1 + @SQL3) */
		/* select @ParameterCustomer */
		/* Select @ParamSql2 */
END



/* TRANTYPE 6 - Döviz listesi ve varsayılan döviz sembolü. */
IF @Trantype = 6
BEGIN
	SET @SQL = ' 
	use ' + @DBNameQ + '
	SELECT [CurrencyID],[CurrencyToken],[PurchasePrice],[SalePrice],[DefaultCurrency],[CurrencyLocation] FROM Currency (NOLOCK) 
				SELECT CurrencyToken FROM Currency (NOLOCK)  WHERE DefaultCurrency=1'



	EXEC SP_EXECUTESQL @SQL
END



/* TRANTYPE 77 - PriceID ile sipariş oluşturma (CevizSatış); kupon kontrolü ve kullanım artırma dahil.
   NOT: Bu dalda USE yok; prosedürün veritabanında çalışır. */
IF @Trantype = 77 /* Cart detaile PriceID ekledim CEvizsatis */
BEGIN
	SELECT @SQL1 = ' DECLARE @LASTID INT ,@CouponValue decimal(18,2)=0,@CouponChangeID int=0,@CouponValueTaxOut decimal(18,6)
	
	IF NOT EXISTS(SELECT * FROM CartDetail (NOLOCK)  WHERE CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''')
	BEGIN
		SELECT 0 as OrderID,0 as CouponValue ,0  as CouponChangeID
	END
	ELSE
	BEGIN
if  ''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + '''<>''''
	BEGIN
	
	SELECT      @CouponValueTaxOut=Coupon.CouponValue,@CouponValue=
	CASE [Coupon].CouponChangeID
		WHEN 1 THEN CAST ([Coupon].CouponValue   AS DECIMAL(18,2))  
		WHEN 2 THEN CAST(([Coupon].CouponValue * 1.2) AS DECIMAL(18,2))
		ELSE 0
 
	END
		,@CouponChangeID=Coupon.CouponChangeID
		FROM         CouponCode (NOLOCK)  INNER JOIN
					  Coupon (NOLOCK) ON CouponCode.CouponID = Coupon.CouponID
		WHERE     (CouponCode.CouponCode = ''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + 
		''') AND (Coupon.Active = 1)
		and convert(char(11) , getdate() , 120) between Coupon.CouponStartDate and Coupon.CouponEndDate and isnull(CouponCode.usage,0)<Coupon.CouponMaxUsage
	IF  isnull(@CouponChangeID,0)=0
	BEGIN
		SELECT -1 as OrderID,0 as CouponValue ,0  as CouponChangeID
		RETURN
	END
	ELSE
	BEGIN
	update  CouponCode set Usage=isnull(Usage,0)+1 where CouponCode=''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + 
		''' 
	END
END
		INSERT INTO [Order]
		(CurrencyID, CurrencyIDToChange, ExchangePrice, ExchangePriceToChange, 
		OrderNote,DeliveryDate,LicenceFormID, OrderDate, ShippingCompanyID, OrderStatusID, CustomerID,PaymentMethodID,
		DeliveryAddressID,BillingAddressID,DeliveryAddress,DeliveryCountryID,
		DeliveryCityID,DeliveryCountyID,BillingAddress,BillingCountryID,BillingCityID,BillingCountyID,
		ShippingPrice, ShippingTaxRatio,BillingName,PriceInText,TaxOffice,TaxNo,PhoneNumber,BillingDistrictID,DeliveryDistrictID,BonusAmount,
		PromotionalDiscount,CouponCode,CouponChangeID,CouponValue)
	
		SELECT Currency.CurrencyID as CurrencyID,isnull(CurrencyToChange.CurrencyID,1) as CurrencyIDToChange,Currency.' + @PriceByQ + ' as ExchangePrice, isnull(CurrencyToChange.' + @PriceByQ + ',1) AS ExchangePriceToChange,  
		Cart.OrderNote,Cart.DeliveryDate,Cart.LicenceFormID, GETDATE(), Cart.ShippingCompanyID, 1,Cart.CustomerID,  ' + CAST(@PaymentMethodID AS NVARCHAR) + 
		'AS PaymentMethodID,
		Cart.DeliveryAddressID, Cart.BillingAddressID,  DeliveryAddress.Address + '' '' + isnull(DeliveryAddress.PostCode,'''') AS DeliveryAddress, DeliveryAddress.CountryID AS DeliveryCountryID, 
		DeliveryAddress.CityID AS DeliveryCityID, DeliveryAddress.CountyID AS DeliveryCountyID, BillingAddress.Address + '' '' + isnull(BillingAddress.PostCode,'''')  AS BillingAddress, 
		BillingAddress.CountryID AS BillingCountryID, BillingAddress.CityID AS BillingCityID, BillingAddress.CountyID AS BillingCountyID, Cart.ShippingPrice, 
		Cart.ShippingTaxRatio,
		case isnull(BillingAddress.BillingName,'''')
		when '''' then  Customer.FirstName + '' '' + Customer.LastName
		else BillingAddress.BillingName
		End As BillingName,''' + REPLACE(@PriceInText, '''', '''''') + '''
		,BillingAddress.TaxOffice,BillingAddress.TaxNo,DeliveryAddress.PhoneNumber,BillingAddress.DistrictID,DeliveryAddress.DistrictID,  ' + CAST(@BonusAmount AS NVARCHAR) + ' as BonusAmount,  ' + CAST(@PromotionalDiscount AS NVARCHAR) + 
		' as PromotionalDiscount,''' + REPLACE(CAST(isnull(@CouponCode, '') AS NVARCHAR(250)), '''', '''''') + ''',@CouponChangeID,@CouponValueTaxOut'



	/* FROM         Language INNER JOIN */
	/* Currency AS CurrencyToChange ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) CROSS JOIN */
	/* Currency INNER JOIN */
	/* ShippingCompany ON Currency.CurrencyID = ShippingCompany.CurrencyID INNER JOIN */
	/* Cart ON ShippingCompany.ID = Cart.ShippingCompanyID LEFT OUTER JOIN */
	/* CustomerAddress AS DeliveryAddress ON Cart.DeliveryAddressID = DeliveryAddress.CustomerAddressID LEFT OUTER JOIN */
	/* CustomerAddress AS BillingAddress ON Cart.BillingAddressID = BillingAddress.CustomerAddressID INNER JOIN */
	/* Customer ON Customer.CustomerID=Cart.CustomerID */
	SET @SQL2 = ' 	
		FROM         Language (NOLOCK)  LEFT OUTER JOIN
		Currency AS CurrencyToChange (NOLOCK)  ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) CROSS JOIN
		Customer (NOLOCK)  INNER JOIN
		Cart (NOLOCK)  ON Customer.CustomerID = Cart.CustomerID LEFT OUTER JOIN
		Currency (NOLOCK)  RIGHT OUTER JOIN
		ShippingCompany (NOLOCK)  ON Currency.CurrencyID = ShippingCompany.CurrencyID ON 
		Cart.ShippingCompanyID = ShippingCompany.ID LEFT OUTER JOIN
		CustomerAddress AS DeliveryAddress (NOLOCK)  ON Cart.DeliveryAddressID = DeliveryAddress.CustomerAddressID LEFT OUTER JOIN
		CustomerAddress AS BillingAddress (NOLOCK)  ON Cart.BillingAddressID = BillingAddress.CustomerAddressID
		
		
		WHERE Cart.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''AND Language.Code =''' + @LanguageCodeS + 
		'''
		
		

		SET @LASTID=SCOPE_IDENTITY()
		
	 INSERT INTO OrderDetail(OrderID, ProductID, TaxRatio, Price, Quantity, ProductVariationID, VariationID,ExchangePrice,ExchangePriceToChange,CurrencyID,CurrencyIDToChange,PriceChangeID,PriceValue)
		SELECT distinct @LASTID, CartDetail.ProductID, Product.TaxRatio, CAST(Price.Price as decimal(18,6)), CartDetail.Quantity,
		CartDetail.ProductVariationID, CartDetail.VariationID,Currency.' + @PriceByQ + ' as ExchangePrice, 
		isnull(CurrencyToChange.' + @PriceByQ + 
		',1) AS ExchangePriceToChange, Currency.CurrencyID,isnull(CurrencyToChange.CurrencyID,1) as CurrencyIDToChange,PriceDiscount.PriceChangeID,PriceDiscount.PriceValue
		From Cart (NOLOCK)  INNER JOIN
		CartDetail (NOLOCK)  ON Cart.CustomerID = CartDetail.CustomerID INNER JOIN
		Product (NOLOCK)  ON CartDetail.ProductID = Product.ProductID INNER JOIN
		ProductVariation (NOLOCK)  ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
		Price (NOLOCK)  ON CartDetail.PriceID = Price.PriceID LEFT OUTER JOIN
		Price AS PriceDiscount (NOLOCK)  ON Price.PriceID = PriceDiscount.PriceID INNER JOIN 
		Customer (NOLOCK)  ON Cart.CustomerID = Customer.CustomerID INNER JOIN
		ProductLanguage (NOLOCK)  ON Product.ProductID = ProductLanguage.ProductID INNER JOIN
		Language (NOLOCK)  left JOIN
		Currency AS CurrencyToChange (NOLOCK)  ON Language.CartCurrencyID = isnull(CurrencyToChange.CurrencyID,1) ON 
		ProductLanguage.LanguageCode = Language.Code INNER JOIN
		Currency (NOLOCK)  ON Product.CurrencyID = Currency.CurrencyID
		WHERE CartDetail.CustomerID=''' 
		+ CAST(@CustomerID AS NVARCHAR(50)) + '''  AND ProductLanguage.LanguageCode = ''' + @LanguageCodeS + ''''



	IF @CartID IS NOT NULL
	BEGIN
		SET @SQL2 += ' AND CartDetail.CartID=' + CAST(@CartID AS NVARCHAR(50)) + ' '
	END



	SELECT @SQL3 = ''



	DECLARE CursorFilter CURSOR
	FOR
	SELECT BonusDetailsId
		,OUT
	FROM @BonusTable



	OPEN CursorFilter



	FETCH NEXT
	FROM CursorFilter
	INTO @BonusDetailsId
		,@Out



	WHILE @@FETCH_STATUS = 0
	BEGIN
		SELECT @SQL3 += 'insert into BonusOrderDetails (BonusDetailsID,Out,OrderID) values(' + CAST(@BonusDetailsId AS NVARCHAR(100)) + ',' + CAST(@Out AS NVARCHAR(100)) + ',@LASTID)'



		FETCH NEXT
		FROM CursorFilter
		INTO @BonusDetailsId
			,@Out
	END



	CLOSE CursorFilter



	DEALLOCATE CursorFilter



	/* Bu bölüm sipariş verdiğinde renk beden tükenince o ürünü sıfırlıyoruz ki tükendi yazsın */
	/* SELECT @SQL3+=' */
	/* update  ProductVariation 	set  StockNumber=0 	from  product inner join */
	/* (select top 1 isnull(StockNumber-StockNumberBuffer,0) as  StockNumber,productvariation.productId  from  productvariation */
	/* inner join  cartdetail on productvariation.ProductID =cartdetail.ProductID and CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''  and productvariation.VariationID<>0 */
	/* where   isnull(StockNumber-StockNumberBuffer,0)>0 order by 1 desc) */
	/* as tbl1 on tbl1.ProductID=Product.ProductID and tbl1.StockNumber=0 inner join */
	/* ProductVariation on ProductVariation.ProductID=Product.ProductID and ProductVariation.VariationID=0 ' */
	/* SELECT @SQL3+=	' */
	/* declare @BonusAmount1  float */
	/* declare @Duration1  datetime=null */
	/* Declare @ROWCOUNT1 INT,@BonusDetailsId1 INT */
	/* SELECT @ROWCOUNT1=@@ROWCOUNT */
	/* if @ROWCOUNT1 >0 */
	/* BEGIN */
	/* SELECT top 1 @Duration1=( */
	/* case isnull(BonusType.Duration,0) */
	/* when 0 then NULLIF ( ''1900-01-01 00:00:00.000'' , ''1900-01-01 00:00:00.000'' ) */
	/* else DATEADD(DAY,Duration,GETDATE()) */
	/* end ) */
	/* ,@BonusAmount1=BonusAmount FROM BonusType WHERE active=1  and BonusTypeId=7 */
	/* if not @BonusAmount1 is null */
	/* BEGIN */
	/* if @Duration1 is null */
	/* BEGIN */
	/* select top 1 @BonusDetailsId1=BonusDetailsId from BonusDetails where BonusTypeID=7 and CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and ExpiryDate is  null */
	/* if @BonusDetailsId1 is null */
	/* INSERT INTO BonusDetails(CustomerID,BonusAmount,BonusTypeID,ExpiryDate,Active) VALUES ('''+CAST(@CustomerID AS NVARCHAR(50))+''',@BonusAmount1,7,null,1) */
	/* else */
	/* update BonusDetails set BonusAmount=BonusAmount+@BonusAmount1,ExpiryDate=null where BonusDetailsId=@BonusDetailsId1 */
	/* END */
	/* ELSE */
	/* INSERT INTO BonusDetails(CustomerID,BonusAmount,BonusTypeID,ExpiryDate,Active) VALUES ('''+CAST(@CustomerID AS NVARCHAR(50))+''',@BonusAmount1,7,@Duration1,1) */
	/* END */
	/* END */
	/* ' */
	SET @SQL3 += ' declare @BonusAmount1  float
		SELECT @BonusAmount1=isnull(BonusAmount,0) FROM BonusType (NOLOCK)  WHERE active=1  and BonusTypeId=7 
		SELECT @LASTID as OrderID,@CouponValue as CouponValue ,@CouponChangeID  as CouponChangeID,@BonusAmount1 as BonusAmount'
	SET @SQL3 += ' END'



	EXEC (@SQL1 + @SQL2 + @SQL3)
		/* select @SQL1 + @SQL2 + @SQL3 */
END



/* ÖDEME HATASI */
/* TRANTYPE 8 - ÖDEME HATASI: siparişe hata mesajını yazar, Completed=1 ve OrderStatusID=9 yapar.
   NOT: USE yok (prosedürün veritabanında çalışır) ve OrderID sahipliği kontrol edilmiyor (IDOR). */
IF @Trantype = 8
BEGIN
	SELECT @SQL = ' UPDATE [Order]	SET Completed=1  , PaymentErrorMsg=''' + REPLACE(CAST(@PaymentErrorMsg AS NVARCHAR(800)), '''', '''''') + ''', [Order].OrderStatusID=9  WHERE ID=' + CAST(@OrderID AS NVARCHAR)



	EXEC SP_EXECUTESQL @SQL
END



/* TRANTYPE 10 - Tarih aralığındaki siparişleri toplam tutarlarıyla listeler.
   NOT: Müşteri/firma filtresi YOK; tüm müşterilerin siparişleri döner (bilgi sızıntısı riski). */
IF @Trantype = 10
BEGIN
	SELECT @SQL = 'USE ' + @DBNameQ + '; SELECT
	[Order].ID,[Order].OrderDate, [Order].ShippingNumber,
	PaymentMethodLanguage.Name AS PaymentMethodName, [Order].OrderReferenceNo,
	OrderStatusLanguage.Name AS OrderStatusName,
	CAST(CAST((SUM(OrderDetail.Price*OrderDetail.Quantity*(100+OrderDetail.TaxRatio)/100)/
	[Order].ExchangePriceToChange*[Order].ExchangePrice)+
	([Order].ShippingPrice*(100+[Order].ShippingTaxRatio)/100/[Order].ExchangePriceToChange*
	[Order].ExchangePrice)AS DECIMAL(18,2)) AS NVARCHAR)+
	'' ''+Currency.CurrencyToken AS GeneralTotalPrice
	FROM [Order] (NOLOCK) 
	INNER JOIN OrderDetail (NOLOCK)  ON [Order].ID=OrderDetail.OrderID
	INNER JOIN Currency (NOLOCK)  ON [Order].CurrencyIDToChange=Currency.CurrencyID
	INNER JOIN Customer (NOLOCK)  ON [Order].CustomerID = Customer.CustomerID
	LEFT JOIN PaymentMethodLanguage (NOLOCK)  ON [Order].PaymentMethodID=PaymentMethodLanguage.PaymentMethodID 
	AND PaymentMethodLanguage.LanguageCode=''' + @LanguageCodeS + 
		'''
	INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID = OrderStatus.ID
	INNER JOIN OrderStatusLanguage (NOLOCK)  ON OrderStatus.ID=OrderStatusLanguage.OrderStatusID
	AND OrderStatusLanguage.LanguageCode=''' + @LanguageCodeS + '''
	WHERE convert(date, OrderDate , 103) BETWEEN convert(date,''' + CAST(convert(CHAR(10), @StartDate, 103) AS NVARCHAR) + ''', 103) AND convert(date,''' + CAST(convert(CHAR(10), @EndDate, 103) AS NVARCHAR) + ''', 103)   '



	IF @OrderStatusID <> 0
	BEGIN
		SET @SQL += ' AND [Order].OrderStatusID=' + CAST(@OrderStatusID AS NVARCHAR(10)) + ' '
	END



	IF @ToDate IS NOT NULL
	BEGIN
		SET @SQL += ' AND CAST([Order].OrderDate as DATE)=GETDATE()'
	END



	SET @SQL += ' GROUP BY Customer.FirstName, Customer.LastName, [Order].OrderDate, 
	PaymentMethodLanguage.Name, [Order].OrderReferenceNo, OrderStatus.ID, [Order].ID,
	[Order].ExchangePriceToChange, [Order].ExchangePrice, Currency.CurrencyToken,
	[Order].ShippingPrice, [Order].ShippingTaxRatio,[Order].ShippingNumber,
	OrderStatusLanguage.Name
	ORDER BY [Order].OrderDate Asc'



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 11 - Önceki siparişi tekrar sepete ekler (aktif ürünler); hiç satır eklenmezse ErrCode=1. */
IF @Trantype = 11
BEGIN
	SELECT @SQL = 'USE ' + @DBNameQ + '; 
	INSERT INTO CartDetail(CustomerID, ProductID, ProductVariationID, Quantity,CartTime,expirydate,PRomotionID,IsItcartPRomotion,PriceID)
	SELECT        [Order].CustomerID,OrderDetail.ProductID,OrderDetail.ProductVariationID,OrderDetail.Quantity,0,getdate(),0,0,PriceID
	FROM            [Order] (NOLOCK)  INNER JOIN
                         OrderDetail (NOLOCK)  ON [Order].ID = OrderDetail.OrderID INNER JOIN
                         Product (NOLOCK)  ON Product.ProductID = OrderDetail.ProductID INNER JOIN
                         Price (NOLOCK)  ON OrderDetail.ProductID = Price.ProductID and price.CustomerGroupID=(select CustomerGroupID from customer (NOLOCK)  where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''') 	 
WHERE        (Product.Active = 1) AND ([Order].ID = ' + CAST(@OrderID AS NVARCHAR) + 
		') and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <=OrderDetail.Quantity and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>=OrderDetail.Quantity

DECLARE @check Int = CASE WHEN @@ROWCOUNT = 0 THEN 1 ELSE 0 END
select @check as ErrCode
'



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 3 - Sipariş özet/yazdırma: adresler, tutarlar, ürün satırları, kargo ve banka hesapları.
   NOT: Bu dalda USE yok; prosedürün veritabanında çalışır. */
IF @Trantype = 3
BEGIN
	SET @SQL1 = 
		'SELECT  [Order].BillingAddress + '' '' + isnull(City.Name,'''') +'' ''+ isnull(County.Name,'''')  As BillingAddress,
	DeliveryAddress+ '' '' + isnull(DCity.Name,'''') + '' '' + isnull(DCounty.Name,'''') +'' ''+ isnull([Order].PhoneNumber,'''') AS DeliveryAddress, [Order].OrderDate,
	OrderStatusLanguage.Name AS OrderStatus,Currency.CurrencyToken,[Order].OrderNote,[Order].DeliveryDate,[Order].OrderReferenceNo
	FROM [Order] (NOLOCK) 
	LEFT OUTER JOIN Currency (NOLOCK)  ON [Order].CurrencyIDToChange= Currency.CurrencyID
	LEFT OUTER JOIN City (NOLOCK)  ON [Order].BillingCityID=City.ID
	LEFT OUTER JOIN County (NOLOCK)  ON [Order].BillingCountyID=County.ID
	LEFT OUTER JOIN City (NOLOCK)  AS DCity ON [Order].DeliveryCityID=DCity.ID
	LEFT OUTER JOIN County (NOLOCK)  AS DCounty ON [Order].DeliveryCountyID=DCounty.ID
	INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID=OrderStatus.ID
	INNER JOIN OrderStatusLanguage (NOLOCK)  ON OrderStatusLanguage.OrderStatusID=OrderStatus.ID and LanguageCode=''' 
		+ @LanguageCodeS + ''''



	IF (CAST(@OrderID AS NVARCHAR) = '0')
	BEGIN
		SET @SQL1 += ' WHERE  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END
	ELSE
	BEGIN
		SET @SQL1 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + ' and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' Order By [Order].OrderReferenceNo asc'
	END



	SET @SQL1 += 
		'	SELECT 
	SUM(
		CASE ISNULL(OrderDetail.PriceChangeID,-1)   
		WHEN 1 THEN 
			CAST((100-ISNULL(OrderDetail.PriceValue,0))/100*OrderDetail.Quantity*OrderDetail.Price*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
		WHEN 2 THEN 
			CAST(OrderDetail.Quantity*OrderDetail.PriceValue*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
		 ELSE
			CAST(OrderDetail.Quantity*OrderDetail.Price*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
		END
		)  AS TotalPrice,
	
	CAST(SUM(ISNULL(Payment.TransferDiscountRate,0)*Payment.TaxInTotalPrice/100) 
	AS DECIMAL(18,2)) AS TransferPrice,
	CAST(SUM(ISNULL(Payment.PosRatio,0)*Payment.TaxInTotalPrice/100) 
	AS DECIMAL(18,2)) AS CommissionPrice,(PaymentMethodLanguage.Name) AS PaymentMethod,(PaymentMethod.ID) AS PaymentMethodID
	FROM OrderDetail (NOLOCK) 
	INNER JOIN [Order] (NOLOCK)  ON OrderDetail.OrderID=[Order].ID
	LEFT JOIN Payment (NOLOCK)  ON [Order].ID=Payment.OrderID
	LEFT JOIN PaymentMethod (NOLOCK)  ON [PaymentMethod].ID=[Order].PaymentMethodID
	LEFT JOIN PaymentMethodLanguage (NOLOCK)  ON [PaymentMethod].ID=PaymentMethodLanguage.PaymentMethodID and  PaymentMethodLanguage.languagecode=''' 
		+ @LanguageCodeS + ''''



	IF (CAST(@OrderID AS NVARCHAR) = '0')
	BEGIN
		SET @SQL1 += 'WHERE  OrderDetail.Quantity > isnull(OrderDetail.QuantityDelivered,0) And  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END
	ELSE
	BEGIN
		SET @SQL1 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + ' and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END



	SET @SQL1 += ' GROUP BY Payment.TransferDiscountRate,[Order].ExchangePrice,[Order].ExchangePriceToChange,
	Payment.TaxInTotalPrice,Payment.PosRatio,PaymentMethodLanguage.Name,PaymentMethod.ID
	
	
	
	SELECT [Order].OrderReferenceNo as ID, Product.ProductID, Product.ProductCode, ProductLanguage.ProductName  
	as ProductName 
	, OrderDetail.Quantity,OrderDetail.ProductNote,isnull(OrderDetail.QuantityDelivered,0) as QuantityDelivered,'
	SET @SQL2 = 'CASE ISNULL(OrderDetail.PriceChangeID,-1)   
	WHEN 1 THEN 
			CAST((100-ISNULL(OrderDetail.PriceValue,0))/100*OrderDetail.Price*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	WHEN 2 THEN 
			CAST(OrderDetail.PriceValue*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) 
	 ELSE
			CAST(OrderDetail.Price*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		')) 
	END  AS TotalPrice,

	CASE ISNULL(OrderDetail.PriceChangeID,-1)   
	WHEN 1 THEN 
		CAST((100-ISNULL(OrderDetail.PriceValue,0))/100*OrderDetail.Quantity*OrderDetail.Price*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2))
	WHEN 2 THEN 
			CAST(OrderDetail.Quantity*OrderDetail.PriceValue*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2))
	 ELSE
			CAST(OrderDetail.Quantity*OrderDetail.Price*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2))
	END  AS UnitPrice,
	
	CASE ISNULL(OrderDetail.PriceChangeID,-1)   
	WHEN 1 THEN 
		CAST((100-ISNULL(OrderDetail.PriceValue,0))/100*OrderDetail.Quantity*OrderDetail.Price*OrderDetail.TaxRatio/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	WHEN 2 THEN 
		CAST(OrderDetail.Quantity*OrderDetail.PriceValue*OrderDetail.TaxRatio/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	 ELSE
		CAST(OrderDetail.Quantity*OrderDetail.Price*OrderDetail.TaxRatio/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	END  AS TaxPrice,
	
	CASE ISNULL(OrderDetail.PriceChangeID,-1)   
	WHEN 1 THEN 
			CAST((100-ISNULL(OrderDetail.PriceValue,0))/100*OrderDetail.Quantity*OrderDetail.Price*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	WHEN 2 THEN 
			CAST(OrderDetail.Quantity*OrderDetail.PriceValue*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	 ELSE
			CAST(OrderDetail.Quantity*OrderDetail.Price*(OrderDetail.TaxRatio+100)/100*OrderDetail.ExchangePrice/OrderDetail.ExchangePriceToChange AS DECIMAL(18,2)) 
	END  AS TaxInPrice,
	
 Currency.CurrencyToken,
	ProductVariation.ProductVariationCode
	FROM [Order] (NOLOCK) 
	LEFT OUTER JOIN OrderDetail (NOLOCK)  ON [Order].ID=OrderDetail.OrderID
	LEFT OUTER JOIN Currency (NOLOCK)  ON [Order].CurrencyIDToChange=Currency.CurrencyID
	LEFT OUTER JOIN Product (NOLOCK)  ON OrderDetail.ProductID=Product.ProductID
	LEFT OUTER JOIN ProductVariation (NOLOCK)  ON OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	LEFT OUTER JOIN ProductLanguage (NOLOCK)  ON Product.ProductID=ProductLanguage.ProductID AND ProductLanguage.LanguageCode=''' 
		+ @LanguageCodeS + ''''



	IF (CAST(@OrderID AS NVARCHAR) = '0')
	BEGIN
		SET @SQL2 += ' WHERE  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END
	ELSE
	BEGIN
		SET @SQL2 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + ' and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END



	SET @SQL2 += ' SELECT OrderNote,DeliveryDate,CAST(ShippingPrice*(ShippingTaxRatio+100)/100*[Order].ExchangePrice/[Order].ExchangePriceToChange AS DECIMAL(18,2)) AS ShippingPrice 
	FROM [Order] (NOLOCK) '



	IF (CAST(@OrderID AS NVARCHAR) = '0')
	BEGIN
		SET @SQL2 += ' WHERE  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END
	ELSE
	BEGIN
		SET @SQL2 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + ' and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END



	SET @SQL3 = '
	SELECT BankAccount.ID AS BankAccountID, BankAccount.BankID, Bank.BankName, BankAccount.AccountName, 
	BankAccount.BranchCode, BankAccount.AccountNo, BankAccount.IBanNo,Bank.BankLogo
	FROM BankAccount (NOLOCK) 
	INNER JOIN _TestShopproMain.dbo.Bank (NOLOCK) ON BankAccount.BankID=_TestShopproMain.dbo..Bank.BankID
	INNER JOIN Currency (NOLOCK)  ON Currency.CurrencyID=BankAccount.CurrencyID
	INNER JOIN Language (NOLOCK)  ON Language.CartCurrencyID=Currency.CurrencyID
	WHERE _TestShopproMain.dbo..Bank.Active=1 AND _TestShopproMain.dbo.Bank.Deleted=0 AND Language.Code=''' + @LanguageCodeS + ''' 
	AND BankAccount.Active=1 AND BankAccount.Deleted=0 '



	EXEC (@SQL1 + @SQL2 + @SQL3)
		/* select ( @SQL1 +  @SQL2 +  @SQL3) */
END



/* TRANTYPE 13 - Teslim edilmemiş (bekleyen) sipariş satırları. */
IF @Trantype = 13
BEGIN
	SELECT @SQL1 = 'USE ' + @DBNameQ + '; 
 	SELECT [Order].OrderDate,OrderDetail.Deliverydate,OrderDetail.Quantity,Product.Field2,Product.ManufacturerPartNumber,isnull(OrderDetail.QuantityDelivered,0) as QuantityDelivered ,
	isnull(OrderDetail.Quantity,0)-isnull(OrderDetail.QuantityDelivered,0) as PendingCount,
	
	[Order].OrderReferenceNo as ID ,ProductLanguage.ProductName  as ProductName,isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode , 0 as TaxInPrice, '



	IF @UserAccountID = '00000000-0000-0000-0000-000000000000'
		SET @SQL1 += ' 0 as StockNumber '
	ELSE
		SET @SQL1 += ' Product.StockNumber '



	SET @SQL1 += 
		'
	
	,cast(orderdetail.Price* (1-isnull(orderdetail.Discount1,0)/100)* (1-isnull(orderdetail.Discount2,0)/100)* (1-isnull(orderdetail.Discount3,0)/100)* (1-isnull(orderdetail.Discount4,0)/100)* (1-isnull(orderdetail.Discount5,0)/100)* (1-isnull(orderdetail.Discount6,0)/100)* (1-isnull(orderdetail.Discount7,0)/100)* (1-isnull(orderdetail.Discount8,0)/100)* (1-isnull(orderdetail.Discount9,0)/100)* (1-isnull(orderdetail.Discount10,0)/100)* (1-isnull(orderdetail.Discount11,0)/100)* (1-isnull(orderdetail.Discount12,0)/100)* (1-isnull(orderdetail.Discount13,0)/100)* (1-isnull(orderdetail.Discount14,0)/100)* (1-isnull(orderdetail.Discount15,0)/100) as decimal(18,2)) as Price,

		cast(orderdetail.Price* (1-isnull(orderdetail.Discount1,0)/100)* (1-isnull(orderdetail.Discount2,0)/100)* (1-isnull(orderdetail.Discount3,0)/100)* (1-isnull(orderdetail.Discount4,0)/100)* (1-isnull(orderdetail.Discount5,0)/100)* (1-isnull(orderdetail.Discount6,0)/100)* (1-isnull(orderdetail.Discount7,0)/100)* (1-isnull(orderdetail.Discount8,0)/100)* (1-isnull(orderdetail.Discount9,0)/100)* (1-isnull(orderdetail.Discount10,0)/100)* (1-isnull(orderdetail.Discount11,0)/100)* (1-isnull(orderdetail.Discount12,0)/100)* (1-isnull(orderdetail.Discount13,0)/100)* (1-isnull(orderdetail.Discount14,0)/100)* (1-isnull(orderdetail.Discount15,0)/100)*isnull(OrderDetail.Quantity,1) as decimal(18,2)) as PriceTotal,


  Currency.CurrencyToken
	FROM  OrderDetail (NOLOCK) 
	INNER JOIN  [Product] (NOLOCK)  ON  Product.ProductID=  OrderDetail.ProductID
	INNER JOIN ProductVariation (NOLOCK)  ON OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	INNER JOIN  [Order] (NOLOCK)  ON  OrderDetail.OrderID= [Order].ID   INNER JOIN  ProductLanguage ON  ProductLanguage.ProductID= OrderDetail.ProductID AND ProductLanguage.languagecode=''' 
		+ @LanguageCodeS + '''	
	INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID = OrderStatus.ID
	INNER JOIN Currency (NOLOCK)  on Currency.CurrencyID=OrderDetail.CurrencyIDToChange

	
	'



	IF (CAST(@OrderID AS NVARCHAR) = '0')
	BEGIN
		SET @SQL1 += ' WHERE  OrderDetail.Quantity > isnull(OrderDetail.QuantityDelivered,0) And isnull(OrderDetail.[Close],0)=0 and  ShowOrderStatusToUser&1=1 '
	END
	ELSE
	BEGIN
		SET @SQL1 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + '   and     ShowOrderStatusToUser&1=1 and  isnull(OrderDetail.[Close],0)=0 '
	END



	IF isnull(@CompanyID, 0) <> 0
		SET @SQL1 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL1 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	SET @SQL1 += ' Order by [Order].OrderDate  desc'



	EXEC (@SQL1)
		/* select ( @SQL1) */
END




/* TRANTYPE 133 - Sayfalı bekleyen sipariş satırları + iptal bilgisi ve toplam satır sayısı. */
IF @Trantype = 133
BEGIN
    SET @SQL1 = ''
    SET @SQL2 = ''
    SET @SQL3 = ''
    set @SQL1  = 'USE ' + @DBNameQ + '; '

    IF @Page <> 0
    BEGIN
        IF @Page <> 1
            SET @RowStartIndex = (@Page - 1) * @RowEndIndex
        ELSE
            SET @RowStartIndex = 0
    END

   
    SET @SQL1 += '
    SELECT OrderDetail.ID as OrderDetailID,OrderDetail.CancelStatusID as CancelStatusID, IIF(OrderDetail.CancelStatusID = 2, ISNULL(OrderDetail.QuantityBeforeCancel,0) - ISNULL(OrderDetail.QuantityDelivered,0), 0) AS QuantityCanceled,[Order].OrderDate,OrderDetail.Deliverydate,OrderDetail.Quantity,Product.Field2,Product.ManufacturerPartNumber,isnull(OrderDetail.QuantityDelivered,0) as QuantityDelivered ,
    isnull(OrderDetail.Quantity,0)-isnull(OrderDetail.QuantityDelivered,0) as PendingCount,
    [Order].OrderReferenceNo as ID ,pl.ProductName + ISNULL('' ''+VariationValueLanguage1.Name,'''') + ISNULL('' ''+VariationValueLanguage2.Name,'''')  + ISNULL('' ''+VariationValueLanguage3.Name,'''')   as ProductName
    ,isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode , 0 as TaxInPrice,'''' as CurrencyToken,    (ProductVariation.StockNumber - ProductVariation.StockNumberBuffer) as StockNumber
    ,isnull(nullif(ltrim(rtrim(cast(DAddr.AddressDefinition as nvarchar(700)))),''''), [Order].DeliveryAddress + '' '' + isnull(DCity.Name,'''') + '' '' + isnull(DCounty.Name,'''')) as DeliveryAddress '

    SET @SQL1 += '
    FROM  OrderDetail (NOLOCK)
    INNER JOIN  [Product] (NOLOCK)  ON  Product.ProductID= OrderDetail.ProductID
    INNER JOIN ProductVariation (NOLOCK)  ON OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
    INNER JOIN  [Order] (NOLOCK)  ON  OrderDetail.OrderID= [Order].ID
    INNER JOIN (
        SELECT ProductID, ProductName
        FROM ProductLanguage (NOLOCK)
        WHERE languagecode=''' + @LanguageCodeS + '''
    ) AS pl ON pl.ProductID = OrderDetail.ProductID
    INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID = OrderStatus.ID and ShowOrderStatusToUser&1=1
    LEFT JOIN VariationValueLanguage as VariationValueLanguage1 (NOLOCK)  ON VariationValueLanguage1.VariationValueID=ProductVariation.VariationValueID1 and VariationValueLanguage1.LanguageCode= ''' + @LanguageCodeS + '''
    LEFT JOIN VariationValueLanguage as VariationValueLanguage2 (NOLOCK)  ON VariationValueLanguage2.VariationValueID=ProductVariation.VariationValueID2 and VariationValueLanguage2.LanguageCode= ''' + @LanguageCodeS + '''
    LEFT JOIN VariationValueLanguage as VariationValueLanguage3 (NOLOCK)  ON VariationValueLanguage3.VariationValueID=ProductVariation.VariationValueID3 and VariationValueLanguage3.LanguageCode= ''' + @LanguageCodeS + '''
    LEFT OUTER JOIN City (NOLOCK) AS DCity ON [Order].DeliveryCityID=DCity.ID
    LEFT OUTER JOIN County (NOLOCK) AS DCounty ON [Order].DeliveryCountyID=DCounty.ID
    LEFT OUTER JOIN CustomerAddress (NOLOCK) AS DAddr ON DAddr.CustomerAddressID=[Order].DeliveryAddressID
    '

    IF (CAST(@OrderID AS NVARCHAR) = '0')
    BEGIN
        SET @SQL1 += ' WHERE (OrderDetail.Quantity > isnull(OrderDetail.QuantityDelivered,0) or OrderDetail.QuantityBeforeCancel > isnull(OrderDetail.QuantityDelivered,0)) And (OrderDetail.[Close]=0 or OrderDetail.[Close] IS NULL)  '
    END
    ELSE
    BEGIN
        SET @SQL1 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + '  and (OrderDetail.[Close]=0 or OrderDetail.[Close] IS NULL) '
    END

	IF (@CancelStatusID is not null)
    BEGIN
        SET @SQL1 += ' AND [OrderDetail].CancelStatusID IS NOT NULL and [OrderDetail].CancelStatusID <> 0 '
    END

    IF isnull(@CompanyID, 0) <> 0
        SET @SQL1 += 'and [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) 
    ELSE
        SET @SQL1 += ' and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''

set @SQL1 += ' 
	and isnull([Order]."Close",0 )<>1 
	
	and [Order].OrderStatusID in (1,2,3,4,6) '

    SET @SQL2 += ' Order by [Order].OrderDate desc'

    IF @Page <> 0
        SET @SQL2 += ' OFFSET ' + CAST(@RowStartIndex AS NVARCHAR) + ' ROWS FETCH NEXT ' + CAST(@RowEndIndex AS NVARCHAR) + ' ROWS ONLY '

    /* COUNT: sadece 3 tablo */
    SET @SQL3 = ' select Count([Order].ID) as Count ,' + CAST(@RowEndIndex AS NVARCHAR) + ' as PageRowCount
    FROM OrderDetail (NOLOCK)
    INNER JOIN [Order] (NOLOCK) ON OrderDetail.OrderID = [Order].ID
    INNER JOIN OrderStatus (NOLOCK) ON [Order].OrderStatusID = OrderStatus.ID and ShowOrderStatusToUser&1=1'

    IF (CAST(@OrderID AS NVARCHAR) = '0')
        SET @SQL3 += ' WHERE (OrderDetail.Quantity > isnull(OrderDetail.QuantityDelivered,0) or OrderDetail.QuantityBeforeCancel > isnull(OrderDetail.QuantityDelivered,0)) And (OrderDetail.[Close]=0 or OrderDetail.[Close] IS NULL)  '
    ELSE
        SET @SQL3 += ' WHERE [Order].ID=' + CAST(@OrderID AS NVARCHAR) + ' and (OrderDetail.[Close]=0 or OrderDetail.[Close] IS NULL) '
	
	IF (@CancelStatusID is not null)
    BEGIN
        SET @SQL3 += ' AND [OrderDetail].CancelStatusID IS NOT NULL and [OrderDetail].CancelStatusID <> 0 '
    END

    IF isnull(@CompanyID, 0) <> 0
        SET @SQL3 += 'and [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) 
    ELSE
        SET @SQL3 += ' and [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''

		
set @SQL3 += ' 
	and isnull([Order]."Close",0 )<>1
	
	and [Order].OrderStatusID in (1,2,3,4,6) '


    /* @SQL0 = sadece USE, COUNT öncesinde DB context'i set eder */
    exec (@SQL + @SQL1 + @SQL2  + @SQL3)
END





/* TRANTYPE 12 - Fatura (InvoiceOrder) yazdırma verisi: başlık, adresler, satırlar, KDV özetleri.
   NOT: InvoiceOrderID'nin müşteriye ait olduğu kontrol edilmiyor (IDOR).
   NOT (gereksiz): "@DiscountTypeInvoice = 1 OR 1 = 1" her zaman doğru. 'b2bozdogan' için @CurrencyID iki kez atanıyor (ikincisi geçerli). */
IF @Trantype = 12
BEGIN
	IF @DiscountTypeInvoice = 1
		OR 1 = 1 /* default */
	BEGIN
		SET @SQL = '
	USE ' + @DBNameQ + 
			'

	declare @SumDiscount DECIMAL(18,6)
	declare @SumProductPrice DECIMAL(18,6)
	declare @SumPrice DECIMAL(18,6)
	declare @SumGeneralDiscount DECIMAL(18,6)
	declare  @TransferDiscountRate DECIMAL(18,6)
	declare @TransferDiscountPrice DECIMAL(18,6)
	set @TransferDiscountRate = 0
	select @SumProductPrice=SumProductPrice,@SumPrice=SumPrice,
	
	@SumGeneralDiscount=(SumPrice-SumProductPrice) * isnull(Discount1,0)/100 
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100)* isnull(Discount2,0)/100 
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100)* isnull(Discount3,0)/100  
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100) * (1-isnull(Discount3,0)/100)* isnull(Discount4,0)/100  
	+ (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100) * (1-isnull(Discount3,0)/100)*(1-isnull(Discount4,0)/100)* isnull(Discount5,0)/100
	, @TransferDiscountPrice=  (SumPrice-SumProductPrice) * (1-isnull(Discount1,0)/100) * (1-isnull(Discount2,0)/100) * (1-isnull(Discount3,0)/100)*   (1-isnull(Discount4,0)/100)*   (1-isnull(Discount5,0)/100)* isnull(@TransferDiscountRate,0)/100
	   from ( '
		SET @SQL += ' select [InvoiceOrder].Discount1,[InvoiceOrder].Discount2,[InvoiceOrder].Discount3,[InvoiceOrder].Discount4,[InvoiceOrder].Discount5,



sum( InvoiceOrderDetail.Quantity*InvoiceOrderDetail.Price )-
sum(InvoiceOrderDetail.Quantity*
	InvoiceOrderDetail.Price    *
	 (1-isnull(InvoiceOrderDetail.Discount1,0)/100) * 
	(1-isnull(InvoiceOrderDetail.Discount2,0)/100)*
	(1- isnull(InvoiceOrderDetail.Discount3,0)/100)* 
	(1- isnull(InvoiceOrderDetail.Discount4,0)/100)* 
	 (1-isnull(InvoiceOrderDetail.Discount5,0)/100)* 
	(1- isnull(InvoiceOrderDetail.Discount6,0)/100))as SumProductPrice,
	
	
	
	
	
	cast(sum (InvoiceOrderDetail.Quantity*InvoiceOrderDetail.Price)AS DECIMAL(18,6)) as SumPrice'
		SET @SQL += '	FROM [InvoiceOrder] (NOLOCK)  INNER JOIN InvoiceOrderDetail (NOLOCK)  ON [InvoiceOrder].ID=InvoiceOrderDetail.InvoiceOrderID
	 where InvoiceOrderDetail.[InvoiceOrderID] =' + CAST(@InvoiceOrderID AS NVARCHAR(Max)) + ' 
	  group by [InvoiceOrder].Discount1,[InvoiceOrder].Discount2,[InvoiceOrder].Discount3,[InvoiceOrder].Discount4,[InvoiceOrder].Discount5) as tbl
	  select @SumDiscount= @SumProductPrice+@SumGeneralDiscount '
	END



	SET @SQL += ' 

			declare @CurrencyID int=0 '



SET @sql6 += '
use '+@DBNameQ+';

   SELECT @outCurrencyTokenNumber = isnull(SUM(LEN(CurrencyChangedID)),0)
   FROM 
   (
      SELECT DISTINCT DealerAccountActivity.CurrencyID AS CurrencyChangedID, Currency.CurrencyCode
      FROM DealerAccountActivity 
      INNER JOIN Currency ON DealerAccountActivity.CurrencyID = Currency.CurrencyID
      WHERE DealerAccountActivity.Deleted = 0
'



IF NOT @CompanyID IS NULL
	SET @sql6 += ' AND DealerAccountActivity.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(MAX))
SET @sql6 += '
      UNION 
      SELECT DISTINCT DealerAccountActivity.CurrencyChangedID, Currency.CurrencyCode
      FROM DealerAccountActivity 
      INNER JOIN Currency ON DealerAccountActivity.CurrencyChangedID = Currency.CurrencyID
      WHERE DealerAccountActivity.Deleted = 0
'



IF NOT @UserAccountID IS NULL
BEGIN
	SET @sql6 += ' 
      AND (
         0 = (SELECT IsLimitedUser FROM UserAccount WHERE IsLimitedUser = 0 AND UserAccountID = ''' + CAST(@UserAccountID AS NVARCHAR(MAX)) + ''')
         OR DealerAccountActivity.CompanyID IN (
             SELECT Customer.CompanyID
             FROM Customer
             INNER JOIN CustomerUserAccount ON CustomerUserAccount.CompanyID = Customer.CompanyID
             AND CustomerUserAccount.UserAccountID = ''' + CAST(@UserAccountID AS NVARCHAR(MAX)) + ''')
      )
'
END



IF NOT @CompanyID IS NULL
	SET @sql6 += ' AND DealerAccountActivity.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(MAX))
SET @sql6 += ') AS tbl
'


EXEC sp_executesql @sql6
	,N'@outCurrencyTokenNumber INT OUTPUT'
	,@outCurrencyTokenNumber = @CurrencyTokenNumber OUTPUT



IF isnull(@CurrencyTokenNumber,0) > 1
BEGIN
	set @SQL += '

SET @CurrencyID = (
		SELECT TOP 1 isnull(CurrencyID, 1)
		FROM InvoiceOrderDetail(NOLOCK)
		WHERE InvoiceOrderID = '''++ CAST(@InvoiceOrderID AS NVARCHAR(Max)) ++'''
		);
'
END
ELSE
BEGIN
	
	IF @DBName = 'b2bozdogan'
		SET @SQL += ' 
							SET @CurrencyID = (SELECT CompanyCurrencyID FROM Company (NOLOCK)  WHERE CompanyID=(select CompanyID from Customer (NOLOCK)  where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(Max)) + '''))  '

	
		SET @SQL += ' 
							Set @CurrencyID= (select top 1 isnull(CompanycurrencyID,1) from Company (NOLOCK)  WHERE CompanyID=(select CompanyID from Customer (NOLOCK)  where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(Max)) + ''')) '


END
	


	SET @SQL += 
		' 
			SELECT  @SumDiscount as DiscountPrice,@TransferDiscountPrice as TransferDiscountPrice,[InvoiceOrder].ID as OrderID,[InvoiceOrder].Discount1,[InvoiceOrder].Discount2,[InvoiceOrder].Discount3,[InvoiceOrder].Discount4,[InvoiceOrder].Discount5, 
			 Company.CompanyName  AS CustomerName, 
		 CASE
		WHEN InvoiceOrderReferenceNo IS NOT NULL
		 AND CHARINDEX(''_'', InvoiceOrderReferenceNo) > 0
		 AND CHARINDEX(''_'', InvoiceOrderReferenceNo, CHARINDEX(''_'', InvoiceOrderReferenceNo) + 1) > 0
		THEN
			SUBSTRING(
				InvoiceOrderReferenceNo,
				CHARINDEX(''_'', InvoiceOrderReferenceNo) + 1,
				CHARINDEX(''_'', InvoiceOrderReferenceNo, CHARINDEX(''_'', InvoiceOrderReferenceNo) + 1)
					- CHARINDEX(''_'', InvoiceOrderReferenceNo) - 1
			)
		ELSE InvoiceOrderReferenceNo END AS InvoiceOrderReferenceNo,
	CAST(isnull(ShippingPrice,0)*(100+isnull(InvoiceOrder.ShippingTaxRatio,0))/100 AS DECIMAL(18,6)) AS ShippingPrice,
	CAST(isnull(ShippingPrice,0)*(isnull([InvoiceOrder].ShippingTaxRatio,0))/100 AS DECIMAL(18,6)) AS ShippingTaxPrice,CAST(isnull(ShippingPrice,0) AS DECIMAL(18,6)) as ShippingPriceTaxOut ,isnull(ShippingTaxRatio,0) as ShippingTaxRatio,Cast([InvoiceOrder].InvoiceOrderDate as date) as InvoiceOrderDate,
		isnull([InvoiceOrder].TransferDiscountRate,0) as TransferDiscountRate, Currency.CurrencyToken,CAST(DAY(GETDATE()) AS NVARCHAR(10))+''/''+CAST(MONTH(GETDATE()) AS NVARCHAR(10))+''/''+CAST(YEAR(GETDATE()) AS NVARCHAR(10)) AS EditDate,CAST(DAY(GETDATE()) AS NVARCHAR(10))+''/''+CAST(MONTH(GETDATE()) AS NVARCHAR(10))+''/''+CAST(YEAR(GETDATE()) AS NVARCHAR(10)) AS SendingDate,CONVERT(VARCHAR(5),GETDATE(),108) AS EditTime
	,PriceInText,0 as CouponValueTaxOut,0 as CouponChangeID,Company.TaxOffice,Company.TaxNo,[InvoiceOrder].[Description1] as Description1	,[InvoiceOrder].[Description2] as Description2	,WayBillNo as WayBillNo	

	FROM [InvoiceOrder] (NOLOCK) 
	INNER JOIN Currency (NOLOCK)  ON @CurrencyID=Currency.CurrencyID 
		Inner JOIN  Company (NOLOCK)  ON Company.CompanyID= [InvoiceOrder].CompanyID

	WHERE [InvoiceOrder].ID =' 
		+ CAST(@InvoiceOrderID AS NVARCHAR(Max)) + '  
		
		SELECT  DISTINCT [InvoiceOrder].ID as OrderID,  
	 
	 '''' AS DCountryName, '''' as DCustomerName,'''' as DPhoneNumber,
	 ''''AS DCityName,  '''' AS DCountyName, [InvoiceOrder].DeliveryAddress
	FROM [InvoiceOrder] (NOLOCK) 
	WHERE [InvoiceOrder].ID =' + CAST(@InvoiceOrderID AS NVARCHAR(Max)) + ' 
	
	SELECT DISTINCT [InvoiceOrder].ID as OrderID,'''' as BillingName,'''' as BPhoneNumber,
	'''' AS BCountryName, '''' AS BCityName, '''' AS BCountyName,
	[InvoiceOrder].BillingAddress,[InvoiceOrder].ID
		FROM [InvoiceOrder] (NOLOCK) 
	WHERE [InvoiceOrder].ID =' + CAST(@InvoiceOrderID AS NVARCHAR(Max)) + '  
	'
	SET @SQL2 = 
		' SELECT  CAST(isnull(InvoiceOrderDetail.Discount1,0) AS DECIMAL(18,2)) as Discount1, CAST(isnull(InvoiceOrderDetail.Discount2,0)  AS DECIMAL(18,2)) as Discount2, CAST(isnull(InvoiceOrderDetail.Discount3,0)  AS DECIMAL(18,2)) as Discount3, CAST(isnull(InvoiceOrderDetail.Discount4,0)  AS DECIMAL(18,2)) as Discount4,
	CAST(isnull(InvoiceOrderDetail.Discount5,0)  AS DECIMAL(18,2)) as Discount5, CAST(isnull(InvoiceOrderDetail.Discount6,0)  AS DECIMAL(18,2)) as Discount6,0 as Discount7,
	[InvoiceOrder].ID as InvoiceOrderID,[InvoiceOrder].ID as OrderID,ProductVariation.ProductVariationID,product.productID,StockTypeLanguage.Name AS StockTypeName,InvoiceOrderDetail.ID, Product.ProductCode,Product.Field2,Product.ManufacturerPartNumber, 
	replace(isnull(ProductLanguage.ProductName+'' ''+ isnull(VariationValueLanguageRenk.Name,'' '')+'' ''+isnull(VariationValueLanguageBeden.Name,'' ''),InvoiceOrderDetail.ProductNameWithNoCode),'''''''','' '')  as ProductName, 
	
	InvoiceOrderDetail.Quantity, 
	
	
	CAST(InvoiceOrderDetail.Price/IIF(Currency.CurrencyID=CurrencyToChange.CurrencyID,1,CurrencyToChange.SalePrice/Currency.SalePrice ) AS DECIMAL(18,6))
	  AS UnitPrice,

	  	  	  cast(
			  
			  
			  (
			  
			  
			  CAST(InvoiceOrderDetail.Price/IIF(Currency.CurrencyID=CurrencyToChange.CurrencyID,1,CurrencyToChange.SalePrice/Currency.SalePrice ) AS DECIMAL(18,6))
		/* ferit burayi yoruma ekledi üstü açtı	  cast(ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1)*InvoiceOrderDetail.Price AS DECIMAL(18,6)) */
			  
			  
			  *(1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100) * (1-isnull(InvoiceOrderDetail.Discount4,0)/100) * (1-isnull(InvoiceOrderDetail.Discount5,0)/100) * (1-isnull(InvoiceOrderDetail.Discount6,0)/100) 
 * (1-isnull([Invoiceorder].Discount1,0)/100) * (1-isnull([Invoiceorder].Discount2,0)/100)* (1-isnull([Invoiceorder].Discount3,0)/100)* (1-isnull([Invoiceorder].Discount4,0)/100)* (1-isnull([Invoiceorder].Discount5,0)/100) )/IIF(Currency.CurrencyID=CurrencyToChange.CurrencyID,1,cast(CurrencyToChange.SalePrice/Currency.SalePrice as decimal(18,2))) AS DECIMAL(18,2)) AS DiscountedUnitPrice,



	CAST(  InvoiceOrderDetail.Quantity*  (1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100) * (1-isnull(InvoiceOrderDetail.Discount4,0)/100) * (1-isnull(InvoiceOrderDetail.Discount5,0)/100) * (1-isnull(InvoiceOrderDetail.Discount6,0)/100) 
 * (1-isnull([Invoiceorder].Discount1,0)/100) * (1-isnull([Invoiceorder].Discount2,0)/100)* (1-isnull([Invoiceorder].Discount3,0)/100)* (1-isnull([Invoiceorder].Discount4,0)/100)*CAST(InvoiceOrderDetail.Price AS DECIMAL(18,6))/IIF(Currency.CurrencyID=CurrencyToChange.CurrencyID,1,cast(CurrencyToChange.SalePrice/Currency.SalePrice as decimal(18,2))) AS DECIMAL(18,6))
	  AS TotalPrice,

	
	CAST(InvoiceOrderDetail.Quantity*  	  cast((cast(ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1)*InvoiceOrderDetail.Price AS DECIMAL(18,6))   *(1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100) * (1-isnull(InvoiceOrderDetail.Discount4,0)/100) * (1-isnull(InvoiceOrderDetail.Discount5,0)/100) * (1-isnull(InvoiceOrderDetail.Discount6,0)/100) 
 * (1-isnull([Invoiceorder].Discount1,0)/100) * (1-isnull([Invoiceorder].Discount2,0)/100)* (1-isnull([Invoiceorder].Discount3,0)/100)* (1-isnull([Invoiceorder].Discount4,0)/100)* (1-isnull([Invoiceorder].Discount5,0)/100) )/IIF(Currency.CurrencyID=CurrencyToChange.CurrencyID,1,cast(CurrencyToChange.SalePrice/Currency.SalePrice as decimal(18,2))) AS DECIMAL(18,2))*InvoiceOrderDetail.TaxRatio/100 AS DECIMAL(18,6))
	  AS TaxPrice,

		InvoiceOrderDetail.TaxRatio,ProductVariation.ProductVariationCode,Product.ImageUrl,CurrencyToChange.CurrencyToken,CurrencyToChange.CurrencyCode,Brand.Name as BrandName,
		 isnull(VariationValueLanguageRenk.Name,'''') as VariationDescription1 , isnull(VariationValueLanguageBeden.Name,'''') as VariationDescription2
	FROM [InvoiceOrder] (NOLOCK) 
	INNER JOIN InvoiceOrderDetail (NOLOCK)  ON [InvoiceOrder].ID=InvoiceOrderDetail.InvoiceOrderID '



	IF @DBName = 'b2bozdogan'
		SET @SQL2 += ' LEFT OUTER JOIN Currency (NOLOCK)  ON [InvoiceOrder].CurrencyID=Currency.CurrencyID '
	ELSE
		SET @SQL2 += ' LEFT OUTER JOIN Currency (NOLOCK)  ON [InvoiceOrderDetail].CurrencyID=Currency.CurrencyID '



	SET @SQL2 += '
	LEFT outer join Currency (NOLOCK)  as CurrencyToChange on currencytochange.CurrencyID=@CurrencyID
	LEFT JOIN Product (NOLOCK)  ON InvoiceOrderDetail.ProductID=Product.ProductID
	LEFT JOIN Brand (NOLOCK)  On Brand.BrandID=Product.BrandID
	LEFT JOIN ProductVariation (NOLOCK)  ON InvoiceOrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	LEFT JOIN ProductLanguage (NOLOCK)  ON Product.ProductID=ProductLanguage.ProductID AND ProductLanguage.LanguageCode=''' + @LanguageCodeS + ''' 
	Left join VariationValueLanguage (NOLOCK)  as VariationValueLanguageRenk on VariationValueLanguageRenk.VariationValueID=ProductVariation.VariationValueID1 and VariationValueLanguageRenk.LanguageCode=''' + @LanguageCodeS + ''' 
	Left join VariationValueLanguage (NOLOCK)  as VariationValueLanguageBeden on VariationValueLanguageBeden.VariationValueID=ProductVariation.VariationValueID2 and VariationValueLanguageBeden.LanguageCode=''' + @LanguageCodeS + ''' 

	LEFT OUTER JOIN
	StockTypeLanguage (NOLOCK)  ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
	AND StockTypeLanguage.LanguageCode=''' + @LanguageCodeS + '''

	WHERE [InvoiceOrder].ID =' + CAST(@InvoiceOrderID AS NVARCHAR(Max)) + '  
	
	order by InvoiceOrderDetail.LineNumber
	'
	SET @SQL4 = 
		'

	SELECT distinct  cast(sum(
	

	 CAST(InvoiceOrderDetail.Price/IIF(Currency.CurrencyID=CurrencyToChange.CurrencyID,1,CurrencyToChange.SalePrice/Currency.SalePrice ) AS DECIMAL(18,6))
	/*ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1)*InvoiceOrderDetail.Price  */
	
	
	*InvoiceOrderDetail.Quantity*(1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100) * (1-isnull(InvoiceOrderDetail.Discount4,0)/100) * (1-isnull(InvoiceOrderDetail.Discount5,0)/100) * (1-isnull(InvoiceOrderDetail.Discount6,0)/100) 
 * (1-isnull([Invoiceorder].Discount1,0)/100) * (1-isnull([Invoiceorder].Discount2,0)/100)* (1-isnull([Invoiceorder].Discount3,0)/100)* (1-isnull([Invoiceorder].Discount4,0)/100)* (1-isnull([Invoiceorder].Discount5,0)/100) ) over (partition by InvoiceOrderDetail.InvoiceOrderID) AS DECIMAL(18,2))AS SubTotalPrice,

  cast(sum(ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1)*InvoiceOrderDetail.Price*InvoiceOrderDetail.Quantity*(InvoiceOrderDetail.TaxRatio/100)  * (1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100) * (1-isnull(InvoiceOrderDetail.Discount4,0)/100) * (1-isnull(InvoiceOrderDetail.Discount5,0)/100) * (1-isnull(InvoiceOrderDetail.Discount6,0)/100) 
 * (1-isnull([Invoiceorder].Discount1,0)/100) * (1-isnull([Invoiceorder].Discount2,0)/100)* (1-isnull([Invoiceorder].Discount3,0)/100)* (1-isnull([Invoiceorder].Discount4,0)/100)* (1-isnull([Invoiceorder].Discount5,0)/100))over (partition by InvoiceOrderDetail.InvoiceOrderID)  AS DECIMAL(18,2))AS TaxPrice

,InvoiceOrderDetail.TaxRatio

 ,
 InvoiceOrderDetail.InvoiceOrderID
  ,@SumDiscount DiscountPrice
FROM [InvoiceOrder] (NOLOCK) 
INNER JOIN InvoiceOrderDetail (NOLOCK) 
  ON [InvoiceOrder].ID = InvoiceOrderDetail.InvoiceOrderID
INNER JOIN Currency (NOLOCK) 
  ON ISNULL(InvoiceOrderDetail.CurrencyID, 1) = Currency.CurrencyID
  LEFT outer join Currency as CurrencyToChange (NOLOCK) on currencytochange.CurrencyID=@CurrencyID
WHERE [InvoiceOrder].ID =' 
		+ CAST(@InvoiceOrderID AS NVARCHAR(Max)) + ' 


/*
select top(1) 
isnull(GuidNo,'''')

as GuidNo from DealerAccountActivity (NOLOCK) 
where InvoiceOrderID= ''' + CAST(@InvoiceOrderID AS NVARCHAR(max)) + '''
*/
select null
'



	/* IF @CartType=1 or 1=1 */
	/* Begin */
	/* SET @SQL4=	' */
	/* select *,isnull(cast (SubTotalPrice * (TaxRatio/100) AS DECIMAL(18,6)),0) as TaxPrice  from ( */
	/* select InvoiceOrderID AS OrderID, CurrencyCode,CurrencyToken, case @SumPrice */
	/* when 0 then 0 */
	/* else isnull(cast (((SubTotalPrice)-((SubTotalPrice)/(iif(@SumPrice-@SumProductPrice=0,1,@SumPrice-@SumProductPrice)))*(@SumGeneralDiscount)) AS DECIMAL(18,6)),0) */
	/* End */
	/* as SubTotalPrice,TaxRatio */
	/* from ( */
	/* SELECT  InvoiceOrderDetail.InvoiceOrderID,Currency.CurrencyToken,Currency.CurrencyCode, */
	/* cast(sum(CAST(isnull(InvoiceOrderDetail.ExchangePrice,1)/isnull(InvoiceOrderDetail.ExchangePriceToChange,1)*InvoiceOrderDetail.Quantity*cast(InvoiceOrderDetail.Price AS DECIMAL(18,3)) * (1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100)*(1-isnull(InvoiceOrderDetail.Discount4,0)/100)*(1-isnull(InvoiceOrderDetail.Discount5,0)/100)*(1-isnull(InvoiceOrderDetail.Discount6,0)/100) AS DECIMAL(18,6))) AS DECIMAL(18,6)) */
	/* AS SubTotalPrice,InvoiceOrderDetail.TaxRatio */
	/* FROM [InvoiceOrder] */
	/* INNER JOIN InvoiceOrderDetail ON [InvoiceOrder].ID=InvoiceOrderDetail.InvoiceOrderID */
	/* INNER JOIN Currency ON isnull(InvoiceOrderDetail.CurrencyIDToChange,1)=Currency.CurrencyID */
	/* WHERE [InvoiceOrder].ID ='+CAST(@InvoiceOrderID AS NVARCHAR(Max)) + ' */
	/* group by  InvoiceOrderDetail.InvoiceOrderID,Currency.CurrencyToken,InvoiceOrderDetail.TaxRatio,Currency.CurrencyCode */
	/* ) as tbl) as tbl2 ' */
	/* end */
	/* else IF @CartType=2 */
	/* Begin */
	/* if @DiscountTypeInvoice=0-eta */
	/* SET @SQL4=	' */
	/* select *,cast (SubTotalPrice * (TaxRatio/100) AS DECIMAL(18,6)) as TaxPrice  from ( */
	/* select CurrencyToken, case @SumPrice */
	/* when 0 then 0 */
	/* else cast (((SubTotalPrice)-((SubTotalPrice)/(@SumPrice-@SumProductPrice))*(@SumGeneralDiscount)) AS DECIMAL(18,6)) */
	/* End */
	/* as SubTotalPrice,TaxRatio,CurrencyCode,InvoiceOrderID */
	/* from ( */
	/* SELECT Currency.CurrencyToken,Currency.CurrencyCode, */
	/* cast(sum(CAST(InvoiceOrderDetail.Quantity*cast(InvoiceOrderDetail.Price AS DECIMAL(18,3)) * (1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100)* (1-isnull(InvoiceOrderDetail.Discount4,0)/100)* (1-isnull(InvoiceOrderDetail.Discount5,0)/100)* (1-isnull(InvoiceOrderDetail.Discount6,0)/100) AS DECIMAL(18,6))) AS DECIMAL(18,6)) */
	/* AS SubTotalPrice,InvoiceOrderDetail.TaxRatio,InvoiceOrderDetail.InvoiceOrderID */
	/* FROM [InvoiceOrder] */
	/* INNER JOIN InvoiceOrderDetail ON [InvoiceOrder].ID=InvoiceOrderDetail.InvoiceOrderID */
	/* INNER JOIN Currency ON InvoiceOrderDetail.CurrencyID=Currency.CurrencyID */
	/* INNER JOIN Product ON InvoiceOrderDetail.ProductID=Product.ProductID */
	/* WHERE [InvoiceOrder].ID ='+CAST(@InvoiceOrderID AS NVARCHAR(Max)) + ' */
	/* group by  InvoiceOrderDetail.InvoiceOrderID,Currency.CurrencyToken,InvoiceOrderDetail.TaxRatio,Currency.CurrencyCode */
	/* ) as tbl) as tbl2 ' */
	/* else if @DiscountTypeInvoice=1 */
	/* SET @SQL4=	' */
	/* select CurrencyToken,CurrencyCode,SubTotalPrice, cast (SubTotalPrice * (TaxRatio/100) AS DECIMAL(18,6)) as TaxPrice,TaxRatio,InvoiceOrderID */
	/* from ( */
	/* SELECT Currency.CurrencyToken,Currency.CurrencyCode, */
	/* cast(sum(CAST(InvoiceOrderDetail.Quantity*cast(InvoiceOrderDetail.Price AS DECIMAL(18,6))   * (1-isnull(InvoiceOrderDetail.Discount1,0)/100) * (1-isnull(InvoiceOrderDetail.Discount2,0)/100)* (1-isnull(InvoiceOrderDetail.Discount3,0)/100) *  (1-isnull([InvoiceOrder].Discount1,0)/100) * (1-isnull([InvoiceOrder].Discount2,0)/100) * (1-isnull([InvoiceOrder].Discount3,0)/100)*   (1-isnull([InvoiceOrder].Discount4,0)/100)*   (1-isnull([InvoiceOrder].Discount5,0)/100)* (1-isnull(@TransferDiscountRate,0)/100) AS DECIMAL(18,6))) AS DECIMAL(18,6)) */
	/* AS SubTotalPrice,InvoiceOrderDetail.TaxRatio,InvoiceOrderDetail.InvoiceOrderID */
	/* FROM [InvoiceOrder] */
	/* INNER JOIN InvoiceOrderDetail ON [InvoiceOrder].ID=InvoiceOrderDetail.InvoiceOrderID */
	/* LEFT OUTER JOIN Currency ON [InvoiceOrderDetail].CurrencyID=Currency.CurrencyID */
	/* WHERE [InvoiceOrder].ID   ='+CAST(@InvoiceOrderID AS NVARCHAR(Max)) + ' */
	/* group by  InvoiceOrderDetail.InvoiceOrderID,Currency.CurrencyToken,InvoiceOrderDetail.TaxRatio,Currency.CurrencyCode */
	/* ) as tbl */
	/* ' */
	/* end */
	EXEC (@SQL + @SQL2 + @SQL4)
		/* select (@SQL  +  @SQL2   + @SQL4  ) */
END



/* TRANTYPE 16 - Sipariş satırını yeni miktarla (@Quantity) aynı siparişe kopyalar; not varsa sipariş notunu günceller.
   NOT: OrderID/OrderDetailID sahipliği kontrol edilmiyor (IDOR). */
IF @Trantype = 16
BEGIN
	/* GÜVENLİK: @Quantity NVARCHAR olduğu halde SQL'e sayı olarak (tırnaksız) ekleniyordu -> SQL injection.
	   Sadece sayısal değer kabul edilir; geçersiz değer orijinalde de sözdizimi hatası veriyordu. NULL davranışı aynı. */
	IF @Quantity IS NOT NULL
		AND (TRY_CONVERT(FLOAT, @Quantity) IS NULL OR @Quantity COLLATE Latin1_General_BIN LIKE N'%[^0-9eE.+ -]%')
	BEGIN
		RAISERROR (N'Geçersiz Quantity değeri.', 16, 1)
		RETURN
	END

	SET @SQL = ' 

	 Use ' + @DBNameQ + '
	 	insert into OrderDetail (  ProductID, TaxRatio, Price, Quantity, CurrencyID, ProductVariationID, VariationID, OrderID, PriceChangeID, PriceValue, ExchangePriceToChange, CurrencyIDToChange, ExchangePrice, ProductNote,   QuantityDelivered, Discount1, Discount2, Discount3, Discount4, InvoiceClosed, Discount5, Discount6, Expiry, LicenceKey, LicenceCount, ProductOptionIDS, AppRowID)

 SELECT         ProductID, TaxRatio, Price, ' + CAST(@Quantity AS NVARCHAR(Max)) + ', CurrencyID, ProductVariationID, VariationID,' + CAST(@OrderID AS NVARCHAR(Max)) + ', PriceChangeID, PriceValue, ExchangePriceToChange, CurrencyIDToChange, ExchangePrice, ProductNote,    QuantityDelivered, Discount1, Discount2, Discount3, Discount4, InvoiceClosed, Discount5, Discount6, Expiry, LicenceKey, LicenceCount, ProductOptionIDS, AppRowID
FROM            OrderDetail (NOLOCK)   where   orderDetail.ID  =' + CAST(@OrderDetailID AS NVARCHAR(100)) + '   

	'



	IF (isnull(@OrderNote, '') <> '')
	BEGIN
		SET @SQL += '  Update [Order] set OrderNote=''' + REPLACE(CAST(@OrderNote AS NVARCHAR(max)), '''', '''''') + ''' where ID=' + CAST(@OrderID AS NVARCHAR(Max))
	END



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 18 - Teklif revizyonu: eski teklifi kapatır, revizyon numarasıyla yeni teklif kaydı açar (OrderStatusID=11), yeni ID döner.
   NOT: Sahiplik kontrolü yok (IDOR). */
IF @Trantype = 18
BEGIN
	SET @SQL = '
	USE ' + @DBNameQ + ' 
 
     Update [Order] set [Close]=1 where ID=' + CAST(@OrderID AS NVARCHAR(Max)) + '
	Declare @Count  INT=0
    DECLARE	@ParrentID INT=0
    Select @Count = isnull(Count(ID),0) from [Order] (NOLOCK)  where ParrentID =(Select  ParrentID  From [Order] (NOLOCK)  where ID=' + CAST(@OrderID AS NVARCHAR(100)) + ')
	use ' + @DBNameQ + 
		'; 
	Insert [Order] (CustomerID, PaymentMethodID, OrderStatusID, OrderReferenceNo, BillingAddress, BillingCountryID, BillingCityID, BillingCountyID, DeliveryAddress, DeliveryCountryID, DeliveryCityID, DeliveryCountyID, 
                         GiftWrap, ShippingCompanyID, ShippingNumber, IPAddress, CurrencyInfo, UpdateDate, CreateDate, CurrencyID, BillingAddressID, OrderDate, DeliveryAddressID, StaffComments, ShippingPrice, ShippingCost, 
                         ShippingTaxRatio, TransferDiscountRate, Completed,  PriceBy, ExchangePrice, OrderNote, CurrencyIDToChange, ExchangePriceToChange, Transfer, TCCitizenNo, TaxOffice, TaxNo, PhoneNumber, TotalInText, 
                         PriceInText, BillingName, BillngName, Transfered, DeliveryDistrictID, BillingDistrictID, BonusDetailsId, BonusAmount, CouponValue, CouponChangeID, CouponCode, OrderContract, PaymentErrorMsg, 
                         PromotionalDiscount, DeliveryName, ExpiryPeriod, ExpiryDate, FilePath, Discount1, Discount2, Discount3, Discount4, Discount5, InvoiceClosed, Total, CurrencyID, DeliveryDate, LicenceFormID, 
                         ShippingManagementID, AppRowID, Description, WayBillNo, BookID, ValidityPeriod, ParrentID, ProposalName,OrderType,RevisionNo,[Close])   
						 
						 (select CustomerID, PaymentMethodID, OrderStatusID, OrderReferenceNo, BillingAddress, BillingCountryID, BillingCityID, BillingCountyID, DeliveryAddress, DeliveryCountryID, DeliveryCityID, DeliveryCountyID, 
                         GiftWrap, ShippingCompanyID, ShippingNumber, IPAddress, CurrencyInfo, getdate(), getdate(), CurrencyID, BillingAddressID, getdate(), DeliveryAddressID, StaffComments, ShippingPrice, ShippingCost, 
                         ShippingTaxRatio, TransferDiscountRate, Completed,   PriceBy, ExchangePrice, OrderNote, CurrencyIDToChange, ExchangePriceToChange, Transfer, TCCitizenNo, TaxOffice, TaxNo, PhoneNumber, TotalInText, 
                         PriceInText, BillingName, BillngName, Transfered, DeliveryDistrictID, BillingDistrictID, BonusDetailsId, BonusAmount, CouponValue, CouponChangeID, CouponCode, OrderContract, PaymentErrorMsg, 
                         PromotionalDiscount, DeliveryName, ExpiryPeriod, ExpiryDate, FilePath, Discount1, Discount2, Discount3, Discount4, Discount5, InvoiceClosed, Total, CurrencyID, DeliveryDate, LicenceFormID, 
                         ShippingManagementID, AppRowID, Description, WayBillNo, BookID, ValidityPeriod, isnull(ParrentID,' 
		+ CAST(@OrderID AS NVARCHAR(100)) + ') ParrentID, ProposalName,1,
						 CAST((@Count+1)	 AS NVARCHAR(100))
						  as Count,0 from [Order] (NOLOCK)  where ID=' + CAST(@OrderID AS NVARCHAR(100)) + ') 
						
						 Select @ParrentID=SCOPE_IDENTITY()  
						  Update [Order] set OrderStatusID=11 where ID=@ParrentID  
 
	'
	/* SET @SQL=' DELETE FROM OrderDetail WHERE ID ='+CAST(@OrderID	 AS NVARCHAR(MAX))+' ' */
	SET @SQL += '
  Select @ParrentID

	'



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 19 - Teklifi onaylayıp yeni siparişe çevirir (satırları kopyalar), eski teklifi OrderStatusID=13 yapar.
   NOT: Sahiplik kontrolü yok (IDOR). */
IF @Trantype = 19
BEGIN
	SET @SQL = '
	USE ' + @DBNameQ + 
		' 
    
	  DECLARE	@ParrentID INT=0
	 
 
	Insert [Order] (CustomerID, PaymentMethodID, OrderStatusID, OrderReferenceNo, BillingAddress, BillingCountryID, BillingCityID, BillingCountyID, DeliveryAddress, DeliveryCountryID, DeliveryCityID, DeliveryCountyID, 
                         GiftWrap, ShippingCompanyID, ShippingNumber, IPAddress, CurrencyInfo, UpdateDate, CreateDate, CurrencyID, BillingAddressID, OrderDate, DeliveryAddressID, StaffComments, ShippingPrice, ShippingCost, 
                         ShippingTaxRatio, TransferDiscountRate, Completed,  PriceBy, ExchangePrice, OrderNote, CurrencyIDToChange, ExchangePriceToChange, Transfer, TCCitizenNo, TaxOffice, TaxNo, PhoneNumber, TotalInText, 
                         PriceInText, BillingName, BillngName, Transfered, DeliveryDistrictID, BillingDistrictID, BonusDetailsId, BonusAmount, CouponValue, CouponChangeID, CouponCode, OrderContract, PaymentErrorMsg, 
                         PromotionalDiscount, DeliveryName, ExpiryPeriod, ExpiryDate, FilePath, Discount1, Discount2, Discount3, Discount4, Discount5, InvoiceClosed, Total, CurrencyID, DeliveryDate, LicenceFormID, 
                         ShippingManagementID, AppRowID, Description, WayBillNo, BookID, ValidityPeriod, ParrentID, ProposalName,OrderType,RevisionNo,[Close])   
						 
						 (select CustomerID, PaymentMethodID, 1, OrderReferenceNo, BillingAddress, BillingCountryID, BillingCityID, BillingCountyID, DeliveryAddress, DeliveryCountryID, DeliveryCityID, DeliveryCountyID, 
                         GiftWrap, ShippingCompanyID, ShippingNumber, IPAddress, CurrencyInfo, getdate(), getdate(), CurrencyID, BillingAddressID, getdate(), DeliveryAddressID, StaffComments, ShippingPrice, ShippingCost, 
                         ShippingTaxRatio, TransferDiscountRate, Completed,   PriceBy, ExchangePrice, OrderNote, CurrencyIDToChange, ExchangePriceToChange, Transfer, TCCitizenNo, TaxOffice, TaxNo, PhoneNumber, TotalInText, 
                         PriceInText, BillingName, BillngName, Transfered, DeliveryDistrictID, BillingDistrictID, BonusDetailsId, BonusAmount, CouponValue, CouponChangeID, CouponCode, OrderContract, PaymentErrorMsg, 
                         PromotionalDiscount, DeliveryName, ExpiryPeriod, ExpiryDate, FilePath, Discount1, Discount2, Discount3, Discount4, Discount5, InvoiceClosed, Total, CurrencyID, DeliveryDate, LicenceFormID, 
                         ShippingManagementID, AppRowID, Description, WayBillNo, BookID, ValidityPeriod, isnull(ParrentID,' 
		+ CAST(@OrderID AS NVARCHAR(100)) + ') ParrentID, ProposalName,0,
					0,0 from [Order] (NOLOCK)  where ID=' + CAST(@OrderID AS NVARCHAR(100)) + 
		') 
						
						 Select @ParrentID=SCOPE_IDENTITY()  
					 
					


	insert into OrderDetail (  ProductID, TaxRatio, Price, Quantity, CurrencyID, ProductVariationID, VariationID, OrderID , PriceChangeID, PriceValue, ExchangePriceToChange, CurrencyIDToChange, ExchangePrice, ProductNote,   QuantityDelivered, Discount1, Discount2, Discount3, Discount4, InvoiceClosed, Discount5, Discount6, Expiry, LicenceKey, LicenceCount, ProductOptionIDS, AppRowID)

 SELECT         ProductID, TaxRatio, Price, Quantity , CurrencyID, ProductVariationID, VariationID,@ParrentID, PriceChangeID, PriceValue, ExchangePriceToChange, CurrencyIDToChange, ExchangePrice, ProductNote,    QuantityDelivered, Discount1, Discount2, Discount3, Discount4, InvoiceClosed, Discount5, Discount6, Expiry, LicenceKey, LicenceCount, ProductOptionIDS, AppRowID
FROM            OrderDetail (NOLOCK)   where   OrderID  =' + CAST(@OrderID AS NVARCHAR(100)) + '   

   Update [Order] set OrderStatusID=13 where ID=' + CAST(
			@OrderID AS NVARCHAR(100)) + '




	'



	/* Select  @SQL */
	EXEC SP_EXECUTESQL @SQL
END



/* ================================= */
/* TRANTYPE 17 - Sipariş detay ekranı: başlık/toplamlar, teslimat ve fatura adresi, satırlar, ödeme bilgisi, KDV özetleri.
   ParameterAdmin bit 55 ise depolara bölünmüş siparişler birleştirilerek gösterilir. Yetki: müşteri/firma (veya alt bayi) filtresi var.
   NOT (gereksiz): @FlagIsAdminProc ve @PrintInvoice her zaman 0; ilgili bloklar hiç çalışmaz. "IF 1=11 and ..." dalı ölü koddur. */
IF @Trantype = 17
BEGIN
	/* ordersave ekranı */
	SET @SQL = '	USE ' + @DBNameQ



	IF @UpdateExchangePrice = 1 /* Fatura kesildiğinde kuru güncellesin*/
	BEGIN
		SET @SQL += '	update [orderdetail] set ExchangePrice= Currency.SalePrice
		FROM            OrderDetail (NOLOCK)  INNER JOIN
		Currency (NOLOCK)  ON OrderDetail.CurrencyID = Currency.CurrencyID
		where OrderDetail.[OrderID] =' + CAST(@OrderID AS NVARCHAR(Max)) + ''
		SET @SQL += '	update [orderdetail] set ExchangePriceTochange= Currency.SalePrice
		FROM            OrderDetail (NOLOCK)  INNER JOIN
		Currency (NOLOCK)  ON OrderDetail.CurrencyIDToChange = Currency.CurrencyID
		where OrderDetail.[OrderID] =' + CAST(@OrderID AS NVARCHAR(Max)) + ''
	END



	/* Çağrı Thermoform sipariş detayda teslim edilen ürünlerin toplamını görmek istiyordu. TotalDeliveredPrice alanı ekledim. */


		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
		SET @SQL += ' SELECT sum(tbl.TotalDeliveredDiscountedPrice + tbl.TotalDeliveredTaxPrice) AS TotalDeliveredPrice,
			sum(tbl.TotalDelivered) TotalDelivered, '
		else
		SET @SQL += ' SELECT tbl.TotalDeliveredDiscountedPrice+tbl.TotalDeliveredTaxPrice as TotalDeliveredPrice,
	tbl.TotalDelivered, '
	
	
	SET @SQL += ' Customer.Email as EmailAddresses,  [Order].StartDate, [Order].EndDate, [Order].[Close], [Order].CurrencyID,'



	IF @ParameterCustomer & 4 = 4
		SET @SQL += '0 as SumPrice ,'
	ELSE IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
		SET @SQL += ' SUM(SumPrice) AS SumPrice ,'
	ELSE
		SET @SQL += 'SumPrice as SumPrice ,'

		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
		SET @SQL += 'iif(sum(DiscountTotal) <> 0, sum(SumPrice - DiscountPrice), 0) AS DiscountPrice, '
		else
		SET @SQL += 'iif(DiscountTotal<>0,SumPrice-DiscountPrice,0) as DiscountPrice, 0 as TransferDiscountPrice, '

SET @SQL += '
	 cast(isnull([Order].Discount1,0) as decimal(18,2)) as Discount1, cast(isnull([Order].Discount2,0) as decimal(18,2)) as Discount2,  cast(isnull([Order].Discount3,0) as decimal(18,2)) as Discount3 , cast(isnull([Order].Discount4,0) as decimal(18,2)) as Discount4, cast(isnull([Order].Discount5,0) as decimal(18,2)) as Discount5
	 ,cast([Order].OrderDate as date) as OrderDate,[Order].[Close], '

	 IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	 SET @SQL += ' MAX([Order].ID) AS OrderID,
				isnull([Order].OldOrderID,max([Order].ID)) as OldOrderID, '
	 ELSE
	SET @SQL +=  ' [Order].ID as OrderID,
				isnull([Order].OldOrderID,[Order].ID) as OldOrderID,
	'

	 SET @SQL +=  ' 
	 PaymentMethodLanguage.Name as PaymentMethodName ,[Order].PaymentMethodID as PaymentMethodID, Customer.CustomerID,Customer.FirstName+'' ''+isnull(Customer.LastName,'''') AS CustomerName,
	 
	 UserAccount.FirstName+'' ''+UserAccount.LastName 	 as UserAccountName,
	 UserAccount.FirstName as UserAccountEmail,'

	 IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	 SET @SQL += ' MAX([Order].UpdateDate) AS UpdateDate, '
	 ELSE
	SET @SQL +=  '[Order].UpdateDate, '
	SET @SQL +=  '
	Customer.Email, 
	'

	 IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	 SET @SQL += ' MAX([Order].OrderReferenceNo) AS OrderReferenceNo, '
	 ELSE
	SET @SQL +=  ' [Order].OrderReferenceNo, '
	SET @SQL +=  '
	
	[Order].ExpiryDate,[Order].FilePath,  [Order].OrderNote,[Order].DeliveryDate, isnull([Order].ExpiryPeriod,0) as ExpiryPeriod,
	[Order].StaffComments,
	[Order].OrderStatusID,
	[Order].ShippingNumber,ShippingManagementID,isnull(Shippingcompany.Name,'''') as ShippingCompanyName, '
	

	
	 IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	 begin
	 SET @SQL += ' sum(CAST(isnull([Order].ShippingPrice, 0) * (100 + isnull([Order].ShippingTaxRatio, 0)) / 100 * isnull([Order].ExchangePrice, 0) AS DECIMAL(18, 0))) AS ShippingPrice,
		sum(CAST([Order].ShippingPrice * ([Order].ShippingTaxRatio) / 100 * isnull([Order].ExchangePrice, 0) AS DECIMAL(18, 0))) AS ShippingTaxPrice, 
		CAST(sum(ShippingPrice) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as ShippingPriceTaxOut,
		sum(ShippingTaxRatio) ShippingTaxRatio ,	
			'
	end
	 ELSE
	 begin
	SET @SQL +=  ' CAST(isnull([Order].ShippingPrice,0)*(100+isnull([Order].ShippingTaxRatio,0))/100  * isnull([Order].ExchangePrice,0) AS DECIMAL(18,'+ CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS ShippingPrice,
	CAST([Order].ShippingPrice*([Order].ShippingTaxRatio)/100  * isnull([Order].ExchangePrice,0) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS ShippingTaxPrice,
	CAST(ShippingPrice AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as ShippingPriceTaxOut,
	ShippingTaxRatio, '
	end
	SET @SQL +=  ' [Order].TransferDiscountRate, Currency.CurrencyToken,Currency.CurrencyCode,isnull(isnull(nullif([Order].TaxNo,''''),nullif(Company.TaxNo,'''')),isnull(nullif(Customer.TaxNo,''''),Customer.TCCitizenNo)) as TaxNo,isnull(isnull(nullif([Order].TaxOffice,''''),nullif(Company.TaxOffice,'''')),isnull(nullif(Customer.TaxOffice,''''),'''')) as TaxOffice,CAST(DAY(GETDATE()) AS NVARCHAR(10))+''/''+CAST(MONTH(GETDATE()) AS NVARCHAR(10))+''/''+CAST(YEAR(GETDATE()) AS NVARCHAR(10)) AS EditDate,CAST(DAY(GETDATE()) AS NVARCHAR(10))+''/''+CAST(MONTH(GETDATE()) AS NVARCHAR(10))+''/''+CAST(YEAR(GETDATE()) AS NVARCHAR(10)) AS SendingDate,CONVERT(VARCHAR(5),GETDATE(),108) AS EditTime
	,PriceInText,

	CAST(isnull([order].BonusAmount,0)+isnull(PromotionalDiscount,0) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		'))as BonusAmount,

	isnull(CouponCode,'''') as CouponCode,
	isnull(CouponChangeID,0) as CouponChangeID,

	CAST(isnull([Order].CouponValue,0) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))as CouponValue,

	
	isnull(CouponChangeID,0) as CouponChangeID	,[Order].PaymentErrorMsg, Company.CompanyID, Company.CompanyCode, Company.CompanyName,InvoiceClosed,[Order].ValidityPeriod as ValidityPeriod,OrderStatusLanguage.Name AS OrderStatus, '



	IF @ParameterCustomer & 4 = 4
		SET @SQL += '0 as Total,'
	ELSE IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	 SET @SQL += ' SUM(CAST([Order].Total AS DECIMAL(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) AS Total, '
	ELSE
		SET @SQL += 'CAST([Order].Total AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))as Total,'



	SET @SQL += 'isnull([Order].UseGift,0) as UseGift,
[Order].SubscriptionFlag, [Order].Period, [Order].ErpID, Shippingcompany.CargoUrl, Shippingcompany.ShippingCompanyTaxNr,Customer.customerrole, Null as PromotionalDiscount '
	SET @SQL += '
 FROM [Order] (NOLOCK) 
	LEFT JOIN Currency (NOLOCK) ON [Order].CurrencyID=Currency.CurrencyID
	Left Join Shippingcompany (NOLOCK)  on Shippingcompany.ID=[Order].ShippingcompanyID
	LEFT JOIN Customer (NOLOCK)  ON [Order].CustomerID=Customer.CustomerID
	LEFT JOIN UserAccount (NOLOCK)  ON [Order].UserAccountID=UserAccount.UserAccountID
	LEFT JOIN Company (NOLOCK)  ON [Order].CompanyID=Company.CompanyID
	LEFT JOIN PaymentMethodLanguage (NOLOCK)  ON [Order].PaymentMethodID=PaymentMethodLanguage.PaymentMethodID AND PaymentMethodLanguage.LanguageCode=''' + @LanguageCodeS + ''' 
	INNER JOIN OrderStatus (NOLOCK)  ON [Order].OrderStatusID = OrderStatus.ID
	INNER JOIN OrderStatusLanguage (NOLOCK)  ON OrderStatus.ID=OrderStatusLanguage.OrderStatusID
	AND OrderStatusLanguage.LanguageCode=''' + @LanguageCodeS + ''''
	SET @SQL0 = 
		'

	inner join
	(
		
	select OrderDetail.OrderID, 
	 sum(orderdetail.Quantity) as Total,
	 sum(orderdetail.QuantityDelivered) as TotalDelivered,
	 cast(sum(cast(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Quantity*OrderDetail.Price AS DECIMAL(18,2))*

   (1-iif(isnull(OrderDetail.Discount1,0)=0,0,isnull(OrderDetail.Discount1,0))/100) 
 * (1-iif(isnull(OrderDetail.Discount2,0)=0,0,isnull(OrderDetail.Discount2,0))/100) 
 * (1-iif(isnull(OrderDetail.Discount3,0)=0,0,isnull(OrderDetail.Discount3,0))/100) 
 * (1-iif(isnull(OrderDetail.Discount4,0)=0,0,isnull(OrderDetail.Discount4,0))/100) 
 * (1-iif(isnull(OrderDetail.Discount5,0)=0,0,isnull(OrderDetail.Discount5,0))/100) 
 * (1-iif(isnull(OrderDetail.Discount6,0)=0,0,isnull(OrderDetail.Discount6,0))/100) 
 * (1-iif(isnull([Order].Discount1,0)=0,0,iif(Product.ProductID is null,0,isnull([Order].Discount1,0)))/100) 
 * (1-iif(isnull([Order].Discount2,0)=0,0,iif(Product.ProductID is null,0,isnull([Order].Discount2,0)))/100) 
 * (1-iif(isnull([Order].Discount3,0)=0,0,iif(Product.ProductID is null,0,isnull([Order].Discount3,0)))/100) 
 * (1-iif(isnull([Order].Discount4,0)=0,0,iif(Product.ProductID is null,0,isnull([Order].Discount4,0)))/100) 
 * (1-iif(isnull([Order].Discount5,0)=0,0,iif(Product.ProductID is null,0,isnull([Order].Discount5,0)))/100) 

) AS DECIMAL(18,' 
		+ CAST(@PriceDecimal AS NVARCHAR(1)) + '))
AS DiscountPrice
,sum(	 

 isnull([Order].Discount1,0) 
+isnull([Order].Discount2,0) 
+isnull([Order].Discount3,0) 
+isnull([Order].Discount4,0) 
+isnull([Order].Discount5,0) 
+isnull(OrderDetail.Discount1,0) 
+isnull(OrderDetail.Discount2,0) 
+isnull(OrderDetail.Discount3,0) 
+isnull(OrderDetail.Discount4,0) 
+isnull(OrderDetail.Discount5,0) 
+isnull(OrderDetail.Discount6,0) 

 
) AS DiscountTotal,
cast(sum (Cast(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))*OrderDetail.Quantity  )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		')) 

 as SumPrice,

   Sum(CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.QuantityDelivered * OrderDetail.Price * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0)) / 100) * (1 - ISNULL(OrderDetail.Discount1, 0) / 100) * (1 - ISNULL(OrderDetail.Discount2, 0) / 100) * (1 - ISNULL(OrderDetail.Discount3, 0) / 100) * (1 - ISNULL(OrderDetail.Discount4, 0) / 100) * (1 - ISNULL(OrderDetail.Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount6, 0) / 100) AS decimal(18, 2))) as TotalDeliveredDiscountedPrice,

	
	  CAST(SUM(CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.Price AS decimal(18, 2)) * OrderDetail.Quantity * (OrderDetail.TaxRatio / 100) * (1 - ISNULL(OrderDetail.Discount1, 0) / 100) * (1 - ISNULL(OrderDetail.Discount2, 0) / 100) * (1 - ISNULL(OrderDetail.Discount3, 0) / 100) * (1 - ISNULL(OrderDetail.Discount4, 0) / 100) * (1 - ISNULL(OrderDetail.Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount6, 0) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0)) / 100)) AS decimal(18, 2))  AS TotalDeliveredTaxPrice


	FROM [order] (NOLOCK) INNER JOIN OrderDetail (NOLOCK)  ON [order].ID=OrderDetail.OrderID 
	LEFT JOIN Product (NOLOCK)  ON OrderDetail.ProductID=Product.ProductID'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL0 += '	
		where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL0 += '
		where  OrderDetail.[OrderID] =' + CAST(@OrderID AS NVARCHAR(Max)) + ''
	END



	SET @SQL0 += 'group by OrderDetail.OrderID
	  ) as tbl
	  

	 on tbl.OrderID=[Order].ID

'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL0 += '	
		where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL0 += '
	 WHERE  [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ' 

	'
	END



	/* [Order].OrderStatusID not in (9,10,11,12,13,14) */
	IF isnull(@CompanyID, 0) <> 0
		IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
			SET @SQL0 += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ''
		ELSE /* bayi siparişlerini getirir. ismail */
			SET @SQL0 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL0 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
begin
	 SET @SQL0 += ' GROUP BY Customer.Email
	,[Order].StartDate
	,[Order].EndDate
	,[Order].[Close]
	,[Order].CurrencyID
	,cast(isnull([Order].Discount1, 0) AS DECIMAL(18, 2))
	,cast(isnull([Order].Discount2, 0) AS DECIMAL(18, 2))
	,cast(isnull([Order].Discount3, 0) AS DECIMAL(18, 2))
	,cast(isnull([Order].Discount4, 0) AS DECIMAL(18, 2))
	,cast(isnull([Order].Discount5, 0) AS DECIMAL(18, 2))
	,cast([Order].OrderDate AS DATE)
	,isnull([Order].OldOrderID, [Order].ID)
	,PaymentMethodLanguage.Name
	,[Order].PaymentMethodID
	,Customer.CustomerID
	,Customer.FirstName
	,Customer.LastName
	,UserAccount.FirstName
	,UserAccount.LastName
	,[Order].ExpiryDate
	,[Order].FilePath
	,[Order].OrderNote
	,[Order].DeliveryDate
	,isnull([Order].ExpiryPeriod, 0)
	,[Order].StaffComments
	,[Order].OrderStatusID
	,[Order].ShippingNumber
	,ShippingManagementID
	,isnull(Shippingcompany.Name, '''')
	,CAST(ShippingPrice AS DECIMAL(18, 0))
	,[Order].TransferDiscountRate
	,Currency.CurrencyToken
	,Currency.CurrencyCode
	,isnull(isnull(nullif([Order].TaxNo, ''''), nullif(Company.TaxNo, '''')), isnull(nullif(Customer.TaxNo, ''''), Customer.TCCitizenNo))
	,isnull(isnull(nullif([Order].TaxOffice, ''''), nullif(Company.TaxOffice, '''')), isnull(nullif(Customer.TaxOffice, ''''), ''''))
	,PriceInText
	,PromotionalDiscount
	,isnull(CouponCode, '''')
	,isnull(CouponChangeID, 0)
	,CAST(isnull([Order].CouponValue, 0) AS DECIMAL(18, 0))
	,[Order].PaymentErrorMsg
	,Company.CompanyID
	,Company.CompanyCode
	,Company.CompanyName
	,InvoiceClosed
	,[Order].ValidityPeriod
	,OrderStatusLanguage.Name
	,isnull([Order].UseGift, 0)
	,[Order].SubscriptionFlag
	,[Order].Period
	,[Order].ErpID
	,Shippingcompany.CargoUrl
	,Shippingcompany.ShippingCompanyTaxNr
	,Customer.customerrole
	,[Order].BonusAmount
	,[Order].OldOrderID
	,CouponValue
	'

	SET @SQL0 += ' ORDER BY  MAX([Order].ID)  '
end
else
begin
	SET @SQL0 += ' ORDER BY  [Order].ID  '
end
	SET @SQL1 = '
	
	SELECT DISTINCT [Order].ID as OrderID,  '''' AS DAddressDefinition,
	[Order].DeliveryAddressFirstName+'' ''+[Order].DeliveryAddressLastName AS DCustomerName, 
	[Order].PhoneNumber AS DPhoneNumber, CountryLanguage.Name AS DCountryName, 
	City.Name AS DCityName, County.Name AS DCountyName, [Order].DeliveryAddress

	FROM [Order] (NOLOCK) 
	LEFT OUTER JOIN CountryLanguage (NOLOCK) ON [Order].DeliveryCountryID = CountryLanguage.CountryID
	AND CountryLanguage.LanguageCode=''' + @LanguageCodeS + '''
	LEFT OUTER JOIN City (NOLOCK)  ON [Order].DeliveryCityID = City.ID
	LEFT OUTER JOIN County (NOLOCK)  ON [Order].DeliveryCountyID = County.ID
	LEFT JOIN Company  (NOLOCK) ON [Order].CompanyID=Company.CompanyID'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL1 += '
			where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL1 += '
	 WHERE  [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + '
	

	'
	END



	/* [Order].OrderStatusID not in (9,10,11,12,13,14) */
	IF isnull(@CompanyID, 0) <> 0
		IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
			SET @SQL1 += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ''
		ELSE /* bayi siparişlerini getirir. ismail */
			SET @SQL1 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL1 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	SET @SQL1 += '

	SELECT DISTINCT
	[Order].ID AS OrderID,
	[Order].BillingName AS BAddressDefinition,
	[Order].DeliveryAddressFirstName + '' '' + [Order].DeliveryAddressLastName AS BCustomerName,
	[Order].PhoneNumber AS  BPhoneNumber,
	CountryLanguage.Name AS BCountryName,
	City.Name AS BCityName,
	County.Name AS BCountyName,
	[Order].BillingAddress,
	[Order].BillingName,
	[Order].ID,
	[Order].TaxOffice,
	[Order].TaxNo
	FROM [Order] (NOLOCK) 
	LEFT OUTER JOIN CountryLanguage (NOLOCK) 
	ON [Order].BillingCountryID = CountryLanguage.CountryID
	AND CountryLanguage.LanguageCode = ''' + @LanguageCodeS + '''
	LEFT OUTER JOIN City (NOLOCK) 
	ON [Order].BillingCityID = City.ID
	LEFT OUTER JOIN County (NOLOCK) 
	ON [Order].BillingCountyID = County.ID
	LEFT JOIN Company (NOLOCK)  ON [Order].CompanyID=Company.CompanyID'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL1 += '
			where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL1 += ' WHERE  [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + '
			'
	END



	IF isnull(@CompanyID, 0) <> 0
		IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
			SET @SQL1 += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ''
		ELSE /* bayi siparişlerini getirir. ismail */
			SET @SQL1 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL1 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''

    Declare @ShippingPriceTitle nvarchar(500)='Kargo Ücreti'
    SELECT @ShippingPriceTitle = Description
    FROM _TestShopproMain.dbo.BankGlobalMessages(NOLOCK)
    WHERE (Code = 'ShippingPrice')
    AND (LanguageCode = CAST(@LanguageCode AS NVARCHAR(25)))

	SET @SQL20 = ' SELECT MainProducts,ProductWeight,ProductVolume,[order].Container,FriendlyName,OEM,Barcode,Null as VariationCode1,ISNULL(VariationValueLanguage1.Name,'''') as  VariationDescription1,Null as  VariationCode2,ISNULL(VariationValueLanguage2.Name,'''') as  VariationDescription2,ProductVariation.StockNumber, ProductVariation.VariationField1, ProductVariation.StockNumber-ProductVariation.StockNumberBuffer as NetStockNumber,OrderDetail.Quantity/isnull(OrderDetail.FixedPurchasecount,1) as FixedPurchasecount,'



	IF @ParameterCustomer & 4 = 4
		SET @SQL20 += '
	0 as DiscountedPrice,
	0 as TotalDiscountedPrice,'
	ELSE
	BEGIN
		SET @SQL20 += '
	cast(

	'



		IF (@ParameterOrders & power(CONVERT(BIGINT, 2), 42) = power(CONVERT(BIGINT, 2), 42)) /*ferit ekledi nukrotech parametrik olarak kdv dahil gösterimi*/
		BEGIN
			SET @SQL20 += '((OrderDetail.TaxRatio+100)/100) *'
		END



		SET @SQL20 += ' orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price * 	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))/100)*
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))/100)*  
	 (1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
			'))as DiscountedPrice,
			cast
 ( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*
	OrderDetail.Quantity *  
	OrderDetail.Price * 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))/100)*
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))/100)*  
	(1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))as TotalDiscountedPrice,
	'
	END



	SET @SQL20 += '

	 '

	IF 1=11 and @DBName = 'b4bersekablo'
		SET @SQL20 += ' '' '' AS StockTypeName,'
	ELSE
		SET @SQL20 += ' StockTypeLanguage.Name AS StockTypeName,'

	SET @SQL20 += ' isnull(StockType.INTLCode,''C62'') as INTLCode,
	 OrderDetail.LicenceKey,cast(isnull(OrderDetail.Discount1,0) as decimal(18,2)) as Discount1 ,cast(isnull(OrderDetail.Discount2,0) as decimal(18,2)) as Discount2 , cast(isnull(OrderDetail.Discount3,0) as decimal(18,2)) as Discount3 ,cast(isnull(OrderDetail.Discount4,0) as decimal(18,2)) as Discount4 , cast(isnull(OrderDetail.Discount5,0) as decimal(18,2)) as Discount5 , cast(isnull(OrderDetail.Discount6,0) as decimal(18,2)) as Discount6 ,OrderDetail.ProductNote,[Order].ID as OrderID,ProductVariation.ProductVariationID,product.productID,OrderDetail.ID,Product.ManufacturerPartnumber,
	 '



	IF @ParameterCustomer & 4 = 4
		SET @SQL200 = '
	 	0 AS PriceWithTax '
	ELSE
		SET @SQL200 = '	
	 cast( (CAST(OrderDetail.Price * (1+OrderDetail.TaxRatio/100) * (1-ISNULL(OrderDetail.Discount1,0)/100) * 
	 (1-ISNULL(OrderDetail.Discount2,0)/100)* (1-ISNULL(OrderDetail.Discount3,0)/100) 
	 * (1-ISNULL(OrderDetail.Discount4,0)/100)* (1-ISNULL(OrderDetail.Discount5,0)/100)* 
	 (1-ISNULL(OrderDetail.Discount6,0)/100)*
	 (1-ISNULL([Order].Discount1,0)/100) * (1-ISNULL([Order].Discount2,0)/100) * 
	 (1-ISNULL([Order].Discount3,0)/100)* (1-ISNULL([Order].Discount4,0)/100)* (1-ISNULL([Order].Discount5,0)/100) AS DECIMAL(18,2))) AS DECIMAL(18,2))	AS PriceWithTax '



	SET @SQL200 += '
	 ,Product.Field2,Product.ProductionDate ,isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode, Product.ProductShortCode as ProductShortCode,
	case OrderDetail.ProductID
	when -2 then ''' + REPLACE(CAST(@ShippingPriceTitle AS NVARCHAR(50)), '''', '''''') + '''
	when -1 then ''Vade Farkı''
	else ISNULL(ProductLanguage.ProductName,OrderDetail.ProductNameWithNoCode) + ISNULL('' ''+VariationValueLanguage1.Name,'''') + ISNULL('' ''+VariationValueLanguage2.Name,'''')  + ISNULL('' ''+VariationValueLanguage3.Name,'''') + ISNULL('' ''+CAST(ProductVariation.VariationField1 AS NVARCHAR(500)),'''') 
	END as ProductName, 


	 OrderDetail.Quantity, isnull(OrderDetail.QuantityDelivered,0) as Sendered,isnull(OrderDetail.QuantityDelivered,0) as QuantityDelivered,
	  (isnull(OrderDetail.Quantity,0)-isnull(OrderDetail.QuantityDelivered,0)) as Remaining,  OrderDetail.DeliveryDate, Null as SupplierName, IIF(OrderDetail.CancelStatusID = 2, ISNULL(OrderDetail.QuantityBeforeCancel,0) - ISNULL(OrderDetail.QuantityDelivered,0), 0) AS QuantityCanceled,'



	IF @ParameterCustomer & 4 = 4
		SET @SQL200 += '
		0 AS UnitPrice,
		0 AS TotalPrice,
		0 AS TaxPrice,
		'
	ELSE
	BEGIN
		SET @SQL200 += '
	CAST('



		IF (@ParameterOrders & power(CONVERT(BIGINT, 2), 42) = power(CONVERT(BIGINT, 2), 42)) /*ferit ekledi nukrotech parametrik olarak kdv dahil gösterimi*/
		BEGIN
			SET @SQL200 += '((OrderDetail.TaxRatio+100)/100) *'
		END



		SET @SQL200 += '	orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
	  AS UnitPrice,

	 CAST( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*isnull(OrderDetail.RetailPrice,OrderDetail.Price) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
	  AS RetailPrice,
	  
	  CAST(  OrderDetail.Quantity* CAST(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*iif(ISNULL(OrderDetail.Discount6, 0)<>0,OrderDetail.Price* (1 - ISNULL(OrderDetail.Discount6, 0) / 100),OrderDetail.Price) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
	  AS TotalPrice
	  
	  ,  
	  
	  
	  	cast
 ( '



		IF (@ParameterOrders & power(CONVERT(BIGINT, 2), 42) = power(CONVERT(BIGINT, 2), 42)) /*ferit ekledi nukrotech parametrik olarak kdv dahil gösterimi*/
		BEGIN
			SET @SQL200 += '((OrderDetail.TaxRatio+100)/100) *'
		END



		SET @SQL200 += ' orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price * 	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))/100)*
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))/100)*  
	 (1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))as DiscountedPrice, '



		IF (@ParameterOrders & power(CONVERT(BIGINT, 2), 42) = power(CONVERT(BIGINT, 2), 42)) /*nukrotech kdv dahil gosterimi*/
		BEGIN
			SET @SQL200 += ' 0 *'
		END



		SET @SQL200 += '			cast
 ( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*
	OrderDetail.Quantity *  
	OrderDetail.Price * 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))/100)*
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))/100)*  
	(1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100) *(OrderDetail.TaxRatio/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))as TaxPrice,
		'
	END



	SET @SQL21 = ' 
	OrderDetail.TaxRatio,  ProductVariation.ProductVariationCode
	,orderdetail.RetailPrice,

	iif(ProductVariation.ImageUrl is null ,Product.ImageUrl ,ProductVariation.ImageUrl) as ImageUrl
,
	  Currency.CurrencyToken,Currency.CurrencyCode , orderDetail.deliverydate,orderDetail.ExchangePrice,Brand.Name as BrandName,ProductVariation.Barcode, OrderDetail.Description,  ProductLanguage.ProductShortDescription,Depot.DepotName,iif([Order].OrderStatusID in (5,6),iif(ProductSupport.ProductID IS NULL,0,1),1) as Returned,ProductSupportStatusLanguage.Name, orderdetail.PriceCode
	FROM [Order] (NOLOCK) 
	INNER JOIN OrderDetail  (NOLOCK) ON [Order].ID=OrderDetail.OrderID '
	SET @SQL21 += ' LEFT Join Depot on Depot.DepotID=Orderdetail.DepotID
	LEFT OUTER JOIN Currency (NOLOCK)  ON [OrderDetail].CurrencyIDToChange=Currency.CurrencyID
	LEFT JOIN Product (NOLOCK)  ON OrderDetail.ProductID=Product.ProductID
	LEFT JOIN Brand (NOLOCK) On Brand.BrandID=Product.BrandID
	LEFT JOIN ProductVariation (NOLOCK)  ON OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	LEFT JOIN ProductLanguage (NOLOCK)  ON Product.ProductID=ProductLanguage.ProductID AND ProductLanguage.LanguageCode=''' + @LanguageCodeS + ''' 
		
	LEFT JOIN VariationValueLanguage  as VariationValueLanguage1 (NOLOCK)  ON VariationValueLanguage1.VariationValueID=ProductVariation.VariationValueID1 and VariationValueLanguage1.LanguageCode= ''' + @LanguageCodeS + 
		''' 
LEFT JOIN VariationValueLanguage  as VariationValueLanguage2 (NOLOCK)  ON VariationValueLanguage2.VariationValueID=ProductVariation.VariationValueID2 and VariationValueLanguage2.LanguageCode= ''' + @LanguageCodeS + ''' 
LEFT JOIN VariationValueLanguage  as VariationValueLanguage3 (NOLOCK)  ON VariationValueLanguage3.VariationValueID=ProductVariation.VariationValueID3 and VariationValueLanguage3.LanguageCode= ''' + @LanguageCodeS + ''' 

	'
	SET @SQL3 = ' 

	LEFT  JOIN StockType (NOLOCK)  ON Product.StockTypeID = StockType.ID 
	 LEFT OUTER JOIN
	StockTypeLanguage (NOLOCK)  ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
	AND StockTypeLanguage.LanguageCode=''' + @LanguageCodeS + '''
	left join ProductSupport (NOLOCK)  on ProductVariation.ProductVariationID=ProductSupport.ProductVariationID and isnull([Order].OldOrderID,[order].ID)=ProductSupport.OldOrderID
	left join ProductSupportStatusLanguage (NOLOCK)  on isnull(productsupport.StatusID,1)=ProductSupportStatusLanguage.StatusID and ProductSupportStatusLanguage.LanguageCode=''' + @LanguageCodeS + '''
	LEFT JOIN Company (NOLOCK)  ON [Order].CompanyID=Company.CompanyID'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL3 += '
			where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL3 += ' WHERE [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ' 

	'
	END



	IF isnull(@CompanyID, 0) <> 0
		IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
			SET @SQL3 += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ''
		ELSE /* bayi siparişlerini getirir. ismail */
			SET @SQL3 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL3 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	SET @SQL3 += ' 
	order by Product.ProductCode, ProductLanguage.ProductName

	SELECT [order].ID AS OrderID,[order].PaymentMethodID, PaymentMethodLanguage.Name AS PaymentMethodName, BankAccount.AccountNo, Payment.CreditCardNumber, '



	IF @ParameterCustomer & 4 = 4
		SET @SQL3 += ' 
	 	0 as  TaxInTotalPrice,'
	ELSE
		SET @SQL3 += ' 
	 	CAST(([order].Total)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) TaxInTotalPrice,'



	SET @SQL3 += ' 	
		_TestShopproMain.dbo.Bank.BankName, IbanNo,AccountName,BranchCode ,Payment.PosMonth, Payment.PosRatio, Currency.CurrencyToken,isnull(Payment.PosExpense,0) as PosExpense, isnull(Payment.TransferDiscountRate,0) as TransferDiscountRate,
		[order].OrderReferenceNo as PaymentReferenceNo,Payment.CreditCardHolder
	FROM [order]  (NOLOCK) 
	left join Payment  (NOLOCK) on Payment.orderID=[order].ID
	LEFT JOIN Currency  (NOLOCK) ON [order].CurrencyID = Currency.CurrencyID
	left join PaymentMethod  (NOLOCK) ON [order].PaymentMethodID = PaymentMethod.ID
	LEFT JOIN PaymentMethodLanguage  (NOLOCK) ON PaymentMethod.ID=PaymentMethodLanguage.PaymentMethodID AND PaymentMethodLanguage.LanguageCode=''' + @LanguageCodeS + 
		''' 
	LEFT OUTER JOIN BankAccount  (NOLOCK) ON Payment.BankAccountID=BankAccount.ID
	LEFT OUTER JOIN _TestShopproMain.dbo.Bank  (NOLOCK) ON Payment.BankID=_TestShopproMain.dbo.Bank.BankID
	LEFT JOIN Company  (NOLOCK) ON [Order].CompanyID=Company.CompanyID'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL3 += '
			where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL3 += ' WHERE [order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ''
	END



	IF isnull(@CompanyID, 0) <> 0
		IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
			SET @SQL3 += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ''
		ELSE /* bayi siparişlerini getirir. ismail */
			SET @SQL3 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL3 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	/* Çağrı Lensevi için güncellendi. Kapıda ödeme olduğu zaman total görünmüyordu. Orjinali alta ki */
	/* SELECT [order].ID AS OrderID,[order].PaymentMethodID, PaymentMethodLanguage.Name AS PaymentMethodName, BankAccount.AccountNo, Payment.CreditCardNumber, */
	/* CAST(([order].Total)  AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) TaxInTotalPrice, _TestShopproMain.dbo.Bank.BankName, IbanNo,AccountName,BranchCode ,Payment.PosMonth, Payment.PosRatio, Currency.CurrencyToken,isnull(Payment.PosExpense,0) as PosExpense, isnull(Payment.TransferDiscountRate,0) as TransferDiscountRate, */
	/* [order].OrderReferenceNo as PaymentReferenceNo,Payment.CreditCardHolder */
	/* FROM [order] */
	/* left join Payment on Payment.orderID=[order].ID */
	/* LEFT JOIN Currency ON [order].CurrencyID = Currency.CurrencyID */
	/* left join PaymentMethod ON [order].PaymentMethodID = PaymentMethod.ID */
	/* LEFT JOIN PaymentMethodLanguage ON PaymentMethod.ID=PaymentMethodLanguage.PaymentMethodID AND PaymentMethodLanguage.LanguageCode='''+CAST(@LanguageCode AS NVARCHAR(10))+''' */
	/* LEFT OUTER JOIN BankAccount ON Payment.BankAccountID=BankAccount.ID */
	/* LEFT OUTER JOIN _TestShopproMain.dbo.Bank ON Payment.BankID=_TestShopproMain.dbo.Bank.BankID */
	/* WHERE [order].CustomerID= '''+CAST(@CustomerID AS NVARCHAR(50))+''' and [order].ID ='+CAST(@OrderID AS NVARCHAR(Max)) + ' */
	IF @FlagIsAdminProc = 1
	BEGIN
		/* Invoices - */
		IF @PrintInvoice = 1
			SET @SQL3 += '   select null where 1=0'
		ELSE
			SET @SQL3 += '   select null where 1=0'
	END



	IF @ParameterCustomer & 4 = 4
		SET @SQL4 = '	SELECT 
	0 AS SubTotalPrice,
	0 AS TaxPrice '
	ELSE
		SET @SQL4 = '	SELECT 

cast(sum((orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price)   *OrderDetail.Quantity*(1-isnull(OrderDetail.Discount1,0)/100) * (1-isnull(OrderDetail.Discount2,0)/100)* (1-isnull(OrderDetail.Discount3,0)/100) * (1-isnull(OrderDetail.Discount4,0)/100) * (1-isnull(OrderDetail.Discount5,0)/100) * (1-isnull(OrderDetail.Discount6,0)/100) 
 * (1-iif(Product.ProductID is null,0,isnull([Order].Discount1,0))/100) * (1-iif(Product.ProductID is null,0,isnull([Order].Discount2,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount3,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount4,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount5,0))/100) ) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
			'))AS SubTotalPrice,


  cast(sum((orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price )   *OrderDetail.Quantity*(OrderDetail.TaxRatio/100)  * (1-isnull(OrderDetail.Discount1,0)/100) * (1-isnull(OrderDetail.Discount2,0)/100)* (1-isnull(OrderDetail.Discount3,0)/100) * (1-isnull(OrderDetail.Discount4,0)/100) * (1-isnull(OrderDetail.Discount5,0)/100) * (1-isnull(OrderDetail.Discount6,0)/100) 
 * (1-iif(Product.ProductID is null,0,isnull([Order].Discount1,0))/100) * (1-iif(Product.ProductID is null,0,isnull([Order].Discount2,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount3,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount4,0))/100)* (1-iif(Product.ProductID is null,0,isnull([Order].Discount5,0))/100)) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))AS TaxPrice '



	SET @SQL4 += '
 ,OrderDetail.TaxRatio,
 Currency.CurrencyToken,
 Currency.CurrencyCode,
 max(OrderDetail.OrderID) as OrderID,
 
 sum(cast(Product.ProductWeight*OrderDetail.Quantity as decimal(18,2))) as TotalProductWeight,sum(cast(Product.ProductVolume*orderdetail.quantity as decimal(18,6))) as TotalProductVolume,''' + cast(@Balance AS NVARCHAR(500)) + ''' as AccountBalance
FROM [order] (NOLOCK) INNER JOIN OrderDetail (NOLOCK)  ON [order].ID=OrderDetail.OrderID 
INNER JOIN  Currency (NOLOCK)  ON [OrderDetail].CurrencyIDToChange=Currency.CurrencyID
LEFT JOIN Product (NOLOCK)  ON OrderDetail.ProductID=Product.ProductID
	LEFT JOIN Company (NOLOCK) ON [Order].CompanyID=Company.CompanyID'



	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 55) = power(CONVERT(BIGINT, 2), 55)
	BEGIN
		SET @SQL4 += '
			where  ([order].OldOrderID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ' or "order".ID= ' + CAST(@OrderID AS NVARCHAR(Max)) + ') '
	END
	ELSE
	BEGIN
		SET @SQL4 += ' WHERE  [order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + '

'
	END



	IF isnull(@CompanyID, 0) <> 0
		IF @IsSubDealerOrder = 1 /* alt bayi siparişlerini getirir. ismail */
			SET @SQL4 += 'and   Company.ParrentCompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ''
		ELSE /* bayi siparişlerini getirir. ismail */
			SET @SQL4 += 'and  ([Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' or [Order].CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ')'
	ELSE
		SET @SQL4 += ' and  [Order].CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''



	SET @SQL4 += '

group by OrderDetail.TaxRatio,Currency.CurrencyToken,Currency.CurrencyCode/*,OrderDetail.OrderID*/

	'
	SET @SQL4 += '   select null where 1=0'



	IF @FlagIsAdminProc = 1
	BEGIN
		SET @SQL4 += '   select null where 1=0'
	END



	EXEC (@SQL + @SQL0 + @SQL1 + @SQL20 + @SQL200 + @SQL21 + @SQL3 + @SQL4)
		/* select (@SQL + @SQL0 + @SQL1 + @SQL20+@SQL200 +@SQL21+  @SQL3  + @SQL4) */
END



/* Main Gönder Trantype=17 den kopyalandı */
/* TRANTYPE 21 - Sipariş mail verisi (17'nin sadeleştirilmiş kopyası).
   NOT: Müşteri filtresi yok (IDOR). CartType=1000 dalı orijinalde sözdizimi hatası üretir (FROM sonrası SELECT parçası); davranış korunmuştur. */
IF @Trantype = 21
BEGIN
	/* Değiştirilenler

İlk tabloda OrderDetail.ProductID ile Product tablosu birleştirilmiş. Product tablosunda sadece productID kullanılmış. Product tablosu ile left join kaldırıldı. Product.ProductID olan kısımlar isnull koşulu vardı. Mail gönderme esnasında productID isnull kontrolüne gerek yok. Kaldırıldı
Table1 de ki alanlar azaltıldı. Alanlar azaltılınca gereksiz olan joinler kaldırıdı
Table1 de DeliveryAddress ve BillingAddress eklendi

*/
	SET @SQL = '	USE ' + @DBNameQ



	IF @UpdateExchangePrice = 1 /* Fatura kesildiğinde kuru güncellesin*/
	BEGIN
		SET @SQL += '	update [orderdetail] set ExchangePrice= Currency.SalePrice
		FROM            OrderDetail (NOLOCK)  INNER JOIN
		Currency (NOLOCK)  ON OrderDetail.CurrencyID = Currency.CurrencyID
		where OrderDetail.[OrderID] =' + CAST(@OrderID AS NVARCHAR(Max)) + ''
	END



	IF @FlagIsAdminProc = 1
	BEGIN
		SET @SQL += '	SELECT OrderStatus.ID , OrderStatusLanguage.Name FROM OrderStatus (NOLOCK) 
	LEFT OUTER JOIN OrderStatusLanguage (NOLOCK)  ON OrderStatus.ID=OrderStatusLanguage.OrderStatusID
	AND OrderStatusLanguage.LanguageCode=''' + @LanguageCodeS + ''''
	END



	/* Çağrı Thermoform sipariş detayda teslim edilen ürünlerin toplamını görmek istiyordu. TotalDeliveredPrice alanı ekledim. */
	SET @SQL += ' 
	SELECT   tbl.TotalDeliveredDiscountedPrice + tbl.TotalDeliveredTaxPrice AS TotalDeliveredPrice,
  tbl.Total,
  tbl.TotalDelivered,
  Customer.Email AS EmailAddresses,
  SumPrice AS SumPrice,
  TaxPrice,
  [Order].OrderDate,
  [Order].ID AS OrderID,
  PaymentMethodLanguage.Name AS PaymentMethodName,
  Customer.CustomerID,
  Customer.FirstName + '' '' + ISNULL(Customer.LastName, '''') AS CustomerName,
  [Order].OrderReferenceNo,
  [Order].OrderNote,
  [Order].ShippingNumber,
  ISNULL(Shippingcompany.Name, '''') AS ShippingCompanyName,
  CAST(ISNULL([Order].ShippingPrice, 0) * (100 + ISNULL([Order].ShippingTaxRatio, 0)) / 100 * ISNULL([Order].ExchangePrice, 0) AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		')) AS ShippingPrice,
  Currency.CurrencyToken,
  ISNULL(ISNULL(NULLIF([Order].TaxNo, ''''), NULLIF(Company.TaxNo, '''')), ISNULL(NULLIF(Customer.TaxNo, ''''), Customer.TCCitizenNo)) AS TaxNo,
  ISNULL(ISNULL(NULLIF([Order].TaxOffice, ''''), NULLIF(Company.TaxOffice, '''')), ISNULL(NULLIF(Customer.TaxOffice, ''''), '''')) AS TaxOffice,
  PriceInText,
  CAST(ISNULL([order].BonusAmount, 0) + ISNULL(PromotionalDiscount, 0) AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS BonusAmount,
  ISNULL(CouponCode, '''') AS CouponCode,
  ISNULL(CouponChangeID, 0) AS CouponChangeID,
  CAST(ISNULL([Order].CouponValue, 0) AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS CouponValue,
  ISNULL(CouponChangeID, 0) AS CouponChangeID,
  [Order].PaymentErrorMsg,
  Company.CompanyName,
  CAST([Order].Total AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		')) AS Total,
  ISNULL([Order].UseGift, 0) AS UseGift,
  [Order].ErpID,
  Shippingcompany.CargoUrl,
  [Order].DeliveryAddress,
  [Order].BillingAddress
  FROM [Order] (NOLOCK) 
	LEFT JOIN Currency (NOLOCK)  ON [Order].CurrencyID=Currency.CurrencyID
	Left Join Shippingcompany (NOLOCK)  on Shippingcompany.ID=[Order].ShippingcompanyID
	LEFT JOIN Customer (NOLOCK)  ON [Order].CustomerID=Customer.CustomerID
	LEFT JOIN Company (NOLOCK)  ON [Order].CompanyID=Company.CompanyID
	LEFT JOIN PaymentMethodLanguage (NOLOCK)  ON [Order].PaymentMethodID=PaymentMethodLanguage.PaymentMethodID AND PaymentMethodLanguage.LanguageCode=''' + @LanguageCodeS + ''' '
	SET @SQL0 = '

	inner join
	(
		
	select OrderDetail.OrderID, 
	 sum(orderdetail.Quantity) as Total,
	 sum(orderdetail.QuantityDelivered) as TotalDelivered,

cast(sum (Cast(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))*OrderDetail.Quantity  )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) 

 as SumPrice,

   cast(sum(cast(orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		'))   *OrderDetail.Quantity*(OrderDetail.TaxRatio/100)  * (1-isnull(OrderDetail.Discount1,0)/100) * (1-isnull(OrderDetail.Discount2,0)/100)* (1-isnull(OrderDetail.Discount3,0)/100) * (1-isnull(OrderDetail.Discount4,0)/100) * (1-isnull(OrderDetail.Discount5,0)/100) * (1-isnull(OrderDetail.Discount6,0)/100) 
 * (1-isnull([Order].Discount1,0)/100) * 
   (1-isnull([Order].Discount2,0)/100) * 
   (1-isnull([Order].Discount3,0)/100) * 
   (1-isnull([Order].Discount4,0)/100) * 
   (1-isnull([Order].Discount5,0)/100)) 
   
   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		'))AS TaxPrice,

SUM(CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.QuantityDelivered * OrderDetail.Price * (1 - ISNULL([Order].Discount1, 0) / 100) * (1 - ISNULL([Order].Discount2, 0) / 100) * (1 - ISNULL([Order].Discount3, 0) / 100) * (1 -  ISNULL([Order].Discount4, 0) / 100) * (1 - ISNULL([Order].Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount1, 0) / 100) * (1 - ISNULL(OrderDetail.Discount2, 0) / 100) * (1 - ISNULL(OrderDetail.Discount3, 0) / 100) * (1 - ISNULL(OrderDetail.Discount4, 0) / 100) * (1 - ISNULL(OrderDetail.Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount6, 0) / 100) AS decimal(18, 2))) AS TotalDeliveredDiscountedPrice,

  CAST(SUM(CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.Price AS decimal(18, 2)) * OrderDetail.Quantity * (OrderDetail.TaxRatio / 100) * (1 - ISNULL(OrderDetail.Discount1, 0) / 100) * (1 - ISNULL(OrderDetail.Discount2, 0) / 100) * (1 - ISNULL(OrderDetail.Discount3, 0) / 100) * (1 - ISNULL(OrderDetail.Discount4, 0) / 100) * (1 - ISNULL(OrderDetail.Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount6, 0) / 100) * (1 - ISNULL([Order].Discount1, 0) / 100) * (1 - ISNULL([Order].Discount2, 0) / 100) * (1 - ISNULL([Order].Discount3, 0) / 100) * (1 -  ISNULL([Order].Discount4, 0) / 100) * (1 - ISNULL([Order].Discount5, 0) / 100)) AS decimal(18, 2)) AS TotalDeliveredTaxPrice


	FROM [order] (NOLOCK) INNER JOIN OrderDetail (NOLOCK)  ON [order].ID=OrderDetail.OrderID INNER JOIN Currency (NOLOCK) ON OrderDetail.CurrencyID=Currency.CurrencyID 

	where OrderDetail.[OrderID] =' 
		+ CAST(@OrderID AS NVARCHAR(Max)) + '
	group by OrderDetail.OrderID
	  ) as tbl
	  

	 on tbl.OrderID=[Order].ID

	WHERE [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ' ORDER BY  [Order].ID  

	'
	SET @SQL20 = ' SELECT [order].Container,	cast
 ( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*OrderDetail.Price * 	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))/100)*
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))/100)*  
	 (1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		'))as DiscountedPrice,
		cast
 ( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*
	OrderDetail.Quantity *  
	OrderDetail.Price * 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0))/100)*
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0))/100)* 
	(1- iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0))/100)*  
	(1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))as TotalDiscountedPrice,

	 OrderDetail.ProductNote,
	 '
	SET @SQL200 = '
	 
	 Product.Field2,Product.ProductionDate ,isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode,
	case OrderDetail.ProductID
	when -2 then ''Kargo Ücreti''
	when -1 then ''Vade Farkı''
	else replace(isnull(ProductLanguage.ProductName,''''),'''''''','''')  +'' '' + replace(isnull(OrderDetail.ProductNameWithNoCode,''''),'''''''','''') +'' '' +  isnull(dbo.[FnProductOptionName](''' + @LanguageCodeS + ''',OrderDetail.ProductOptionIDS),'''')  + '' ''  + isnull(VariationDescription1,'''')+ '' '' + isnull(VariationDescription2,'''')+ '' '' + isnull(VariationDescription3,'''')+ '' '' + isnull(VariationDescription4,'''')
	END as ProductName, 

	 OrderDetail.Quantity,
		'
	SET @SQL21 = ' 
		OrderDetail.TaxRatio, 

	  (SELECT TOP 1
    ImageUrl
  FROM ProductImages (NOLOCK) 
  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
  AND ProductID = Product.ProductID
  ORDER BY SortNo)
  AS ImageUrl,

	  Currency.CurrencyToken,BrandLanguage.BrandName as BrandName, OrderDetail.Description,  ProductLanguage.ProductShortDescription
	FROM [Order] (NOLOCK) 
	INNER JOIN OrderDetail (NOLOCK) ON [Order].ID=OrderDetail.OrderID

	LEFT OUTER JOIN Currency (NOLOCK) ON [OrderDetail].CurrencyIDToChange=Currency.CurrencyID
	LEFT JOIN Product (NOLOCK) ON OrderDetail.ProductID=Product.ProductID
		LEFT JOIN BrandLanguage (NOLOCK) On BrandLanguage.BrandID=Product.BrandID AND BrandLanguage.LanguageCode=''' + @LanguageCodeS + 
		''' 
	LEFT JOIN ProductVariation (NOLOCK) ON OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	LEFT JOIN ProductLanguage (NOLOCK) ON Product.ProductID=ProductLanguage.ProductID AND ProductLanguage.LanguageCode=''' + @LanguageCodeS + ''' 
	LEFT JOIN (SELECT VariationValue.VariationCode AS VariationCode1,VariationKeyLanguage.Name + '':'' + VariationValueLanguage.Name AS VariationDescription1, VariationValue.VariationValueID FROM VariationValue (NOLOCK)  INNER JOIN VariationValueLanguage (NOLOCK)  ON VariationValue.VariationValueID = VariationValueLanguage.VariationValueID  and VariationValueLanguage.languagecode=''' + @LanguageCodeS + ''' INNER JOIN VariationKey (NOLOCK)  ON VariationValue.VariationKeyID = VariationKey.VariationKeyID INNER JOIN VariationKeyLanguage (NOLOCK)  ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID and VariationKeyLanguage.languagecode=''' + @LanguageCodeS + 
		''')as  tbl1 on tbl1.VariationvalueID=ProductVariation.VariationValueID1 
			LEFT JOIN (SELECT VariationValue.VariationCode AS VariationCode2,VariationKeyLanguage.Name + '':'' + VariationValueLanguage.Name AS VariationDescription2, VariationValue.VariationValueID FROM VariationValue (NOLOCK)  INNER JOIN VariationValueLanguage (NOLOCK)  ON VariationValue.VariationValueID = VariationValueLanguage.VariationValueID  and VariationValueLanguage.languagecode=''' + @LanguageCodeS + ''' INNER JOIN VariationKey (NOLOCK)  ON VariationValue.VariationKeyID = VariationKey.VariationKeyID INNER JOIN VariationKeyLanguage (NOLOCK)  ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID and VariationKeyLanguage.languagecode=''' + @LanguageCodeS + 
		''') as  tbl2 on tbl2.VariationvalueID=ProductVariation.VariationValueID2
	LEFT JOIN (SELECT VariationValue.VariationCode AS VariationCode3,VariationKeyLanguage.Name + '':'' + VariationValueLanguage.Name AS VariationDescription3, VariationValue.VariationValueID FROM VariationValue (NOLOCK)  INNER JOIN VariationValueLanguage (NOLOCK)  ON VariationValue.VariationValueID = VariationValueLanguage.VariationValueID  and VariationValueLanguage.languagecode=''' + @LanguageCodeS + ''' INNER JOIN VariationKey (NOLOCK)  ON VariationValue.VariationKeyID = VariationKey.VariationKeyID INNER JOIN VariationKeyLanguage (NOLOCK)  ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID and VariationKeyLanguage.languagecode=''' + @LanguageCodeS + 
		''')as  tbl3 on tbl3.VariationvalueID=ProductVariation.VariationValueID3
 LEFT JOIN (SELECT VariationValue.VariationCode AS VariationCode4,VariationKeyLanguage.Name + '':'' + VariationValueLanguage.Name AS VariationDescription4, VariationValue.VariationValueID FROM VariationValue (NOLOCK)  INNER JOIN VariationValueLanguage (NOLOCK)  ON VariationValue.VariationValueID = VariationValueLanguage.VariationValueID  and VariationValueLanguage.languagecode=''' + @LanguageCodeS + ''' INNER JOIN VariationKey (NOLOCK)  ON VariationValue.VariationKeyID = VariationKey.VariationKeyID INNER JOIN VariationKeyLanguage (NOLOCK)  ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID and VariationKeyLanguage.languagecode=''' + @LanguageCodeS + ''')as  tbl4 on tbl1.VariationvalueID=ProductVariation.VariationValueID4

	'



	IF @CartType = 1000 /* farkı CurrencyIDToChange yerine CurrencyId yapılmış gerçek kurlar geliyordu dolar euro bir arada. */
	BEGIN
		SET @SQL20 = '   
	SELECT cast(Barcode as nvarchar(300)) as Barcode, VariationCode1,VariationDescription1,VariationCode2,VariationDescription2,ProductVariation.StockNumber,ProductVariation.StockNumber-ProductVariation.StockNumberBuffer as NetStockNumber, OrderDetail.Quantity/isnull(OrderDetail.FixedPurchasecount,1)  as FixedPurchasecount,
	cast
 ( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*
	OrderDetail.Price *  
	 (1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
			'))as DiscountedPrice,
		cast
 ( orderDetail.ExchangePrice/orderDetail.ExchangePriceToChange*
	OrderDetail.Quantity *  
	OrderDetail.Price * 
	 (1-isnull(OrderDetail.Discount1,0)/100) * 
	(1-isnull(OrderDetail.Discount2,0)/100)*
	(1- isnull(OrderDetail.Discount3,0)/100)* 
	(1- isnull(OrderDetail.Discount4,0)/100)* 
	 (1-isnull(OrderDetail.Discount5,0)/100)* 
	(1- isnull(OrderDetail.Discount6,0)/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
			'))as TotalDiscountedPrice,
	 StockTypeLanguage.Name AS StockTypeName,isnull(StockType.INTLCode,''C62'') as INTLCode,
	OrderDetail.LicenceKey,cast(isnull(OrderDetail.Discount1,0) as decimal(18,2)) as Discount1 ,cast(isnull(OrderDetail.Discount2,0) as decimal(18,2)) as Discount2 , cast(isnull(OrderDetail.Discount3,0) as decimal(18,2)) as Discount3 ,cast(isnull(OrderDetail.Discount4,0) as decimal(18,2)) as Discount4 , cast(isnull(OrderDetail.Discount5,0) as decimal(18,2)) as Discount5 , cast(isnull(OrderDetail.Discount6,0) as decimal(18,2)) as Discount6, OrderDetail.ProductNote,[Order].ID as OrderID,ProductVariation.ProductVariationID,product.productID,OrderDetail.ID,Product.ManufacturerPartnumber, Product.ProductCode,
	case OrderDetail.ProductID
	when -2 then ''Kargo Ücreti''
	when -1 then ''Vade Farkı''
	else replace(ProductLanguage.ProductName,'''''''','''') +'' '' +  isnull(dbo.[FnProductOptionName](''' + @LanguageCodeS + 
			''',OrderDetail.ProductOptionIDS),'''')  
	END as ProductName, 
	OrderDetail.Quantity, OrderDetail.QuantityDelivered,OrderDetail.DeliveryDate,
 Supplier.SupplierName,	CAST(OrderDetail.Price AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
	  AS UnitPrice,	CAST((OrderDetail.Quantity*OrderDetail.Price)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) 
	   TotalPrice,CAST((OrderDetail.Quantity*OrderDetail.Price)*(OrderDetail.TaxRatio/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
			'))
	  AS TaxPrice,OrderDetail.TaxRatio,OrderDetail.TaxExceptionCode,TaxExceptionCodes.Description as TaxExceptionDescription,ProductVariation.ProductVariationCode,	      
	  (SELECT TOP 1
    ImageUrl
  FROM ProductImages (NOLOCK) 
  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
  AND ProductID = Product.ProductID
  ORDER BY SortNo)
  AS ImageUrl,
  Currency.CurrencyToken,Currency.CurrencyCode,
		 orderDetail.deliverydate,orderDetail.ExchangePrice,Brand.Name as BrandName,ProductVariation.Barcode, OrderDetail.Description
	FROM [Order] (NOLOCK)  '
		SET @SQL21 = ' 
	INNER JOIN OrderDetail (NOLOCK)  ON [Order].ID=OrderDetail.OrderID
LEFT JOIN _TestShopproMainAdmin.dbo.TaxExceptionCodes (NOLOCK)  on TaxExceptionCodes.Code=OrderDetail.TaxExceptionCode
	LEFT OUTER JOIN Currency (NOLOCK)  ON [OrderDetail].CurrencyIDToChange=Currency.CurrencyID
	LEFT JOIN Product (NOLOCK)  ON OrderDetail.ProductID=Product.ProductID
	LEFT JOIN Brand (NOLOCK)  On Brand.BrandID=Product.BrandID
	LEFT JOIN ProductVariation (NOLOCK)  ON OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	LEFT JOIN (select  VariationCode as VariationCode1 ,variationvaluelanguage.Name as VariationDescription1,Variationvalue.VariationValueID  from variationvalue (NOLOCK) 
 inner join variationvaluelanguage (NOLOCK)  on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID and languagecode=''' + @LanguageCodeS + 
			''' 	)as  tbl1 on tbl1.VariationvalueID=ProductVariation.VariationValueID1 
			LEFT JOIN (select  VariationCode as VariationCode2,variationvaluelanguage.Name as VariationDescription2,Variationvalue.VariationValueID  from variationvalue (NOLOCK) 
 inner join variationvaluelanguage (NOLOCK)  on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID and languagecode=''' + @LanguageCodeS + ''' 
	)as  tbl2 on tbl2.VariationvalueID=ProductVariation.VariationValueID2
	LEFT JOIN ProductLanguage  (NOLOCK) ON Product.ProductID=ProductLanguage.ProductID AND ProductLanguage.LanguageCode=''' + @LanguageCodeS + ''' 

	WHERE [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ' 
			
	'
	END



	SET @SQL3 = ' 

	WHERE [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ' 
	order by ProductLanguage.ProductName '



	IF @FlagIsAdminProc = 1
	BEGIN
		/* Invoices - */
		IF @PrintInvoice = 1
			SET @SQL3 += '   select null where 1=0'
		ELSE
			SET @SQL3 += '   select null where 1=0'
	END



	SET @SQL4 += '   select null where 1=0'



	EXEC (@SQL + @SQL0 + @SQL1 + @SQL20 + @SQL200 + @SQL21 + @SQL3 + @SQL4)
		/* select (@SQL + @SQL0 + @SQL1 + @SQL20+@SQL200 +@SQL21+  @SQL3  + @SQL4) */
END



/* TRANTYPE 22 - Sipariş özet toplamları ve satır listesi.
   NOT: Müşteri filtresi yok (IDOR). */
IF @Trantype = 22
BEGIN
	SET @SQL = '	USE ' + @DBNameQ



	SELECT @SQL += '
SELECT

  tbl.Total as ProductCount,

  SumPrice AS SumPrice,
  TaxPrice,

  CAST([Order].Total AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS Total
  
FROM [Order] (NOLOCK) 

INNER JOIN (SELECT
  OrderDetail.OrderID,
  SUM(orderdetail.Quantity) AS Total,
  SUM(orderdetail.QuantityDelivered) AS TotalDelivered,
  CAST(SUM(CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.Price AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) * OrderDetail.Quantity) AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS SumPrice,
  CAST(SUM(CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.Price AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		')) * OrderDetail.Quantity * (OrderDetail.TaxRatio / 100) * (1 - ISNULL(OrderDetail.Discount1, 0) / 100) * (1 - ISNULL(OrderDetail.Discount2, 0) / 100) * (1 - ISNULL(OrderDetail.Discount3, 0) / 100) * (1 - ISNULL(OrderDetail.Discount4, 0) / 100) * (1 - ISNULL(OrderDetail.Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount6, 0) / 100) * (1 - ISNULL([Order].Discount1, 0) / 100) * (1 - ISNULL([Order].Discount2, 0) / 100) * (1 - ISNULL([Order].Discount3, 0) / 100) * (1 - ISNULL([Order].Discount4, 0) / 100) * (1 - ISNULL([Order].Discount5, 0) / 100)) AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS TaxPrice
FROM [order] (NOLOCK) 
INNER JOIN OrderDetail (NOLOCK) 
  ON [order].ID = OrderDetail.OrderID
INNER JOIN Currency (NOLOCK) 
  ON OrderDetail.CurrencyID = Currency.CurrencyID
WHERE OrderDetail.[OrderID] =' + CAST(@OrderID AS NVARCHAR(Max)) + ' 
GROUP BY OrderDetail.OrderID) AS tbl
  ON tbl.OrderID = [Order].ID
WHERE [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + 
		' 
ORDER BY [Order].ID
'



	SELECT @SQL1 = '
SELECT
  CAST(orderDetail.ExchangePrice / orderDetail.ExchangePriceToChange * OrderDetail.Quantity * OrderDetail.Price * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount1, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount2, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount3, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount4, 0)) / 100) * (1 - iif(Product.ProductID IS NULL, 0, ISNULL([Order].Discount5, 0)) / 100) * (1 - ISNULL(OrderDetail.Discount1, 0) / 100) * (1 - ISNULL(OrderDetail.Discount2, 0) / 100) * (1 - ISNULL(OrderDetail.Discount3, 0) / 100) * (1 - ISNULL(OrderDetail.Discount4, 0) / 100) * (1 - ISNULL(OrderDetail.Discount5, 0) / 100) * (1 - ISNULL(OrderDetail.Discount6, 0) / 100)* (1+(OrderDetail.TaxRatio / 100)) AS decimal(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + 
		')) AS TotalDiscountedPrice,
	 Product.ProductCode,
  CASE OrderDetail.ProductID
    WHEN -2 THEN ''Kargo Ücreti''
    WHEN -1 THEN ''Vade Farkı''
    ELSE REPLACE(ISNULL(ProductLanguage.ProductName, ''''), '''', '''') + '' '' + REPLACE(ISNULL(OrderDetail.ProductNameWithNoCode, ''''), '''', '''') + '' '' + ISNULL(dbo.[FnProductOptionName](''' + @LanguageCodeS + ''', OrderDetail.ProductOptionIDS), '''') 
  END AS ProductName,
  OrderDetail.Quantity,
  OrderDetail.TaxRatio
FROM [Order] (NOLOCK) 
INNER JOIN OrderDetail (NOLOCK) 
  ON [Order].ID = OrderDetail.OrderID
LEFT JOIN Product (NOLOCK) 
  ON OrderDetail.ProductID = Product.ProductID
LEFT JOIN ProductLanguage (NOLOCK) 
  ON Product.ProductID = ProductLanguage.ProductID
  AND ProductLanguage.LanguageCode = ''' + @LanguageCodeS + '''
WHERE [Order].ID =' + CAST(@OrderID AS NVARCHAR(Max)) + ' 
ORDER BY ProductLanguage.ProductName
'



	EXEC (@SQL + @SQL1)
		/* select @SQL+@SQL1 */
END



/* update orderstatus */
/* TRANTYPE 67 - Sipariş durumunu günceller (müşteri ve firma filtreli). */
IF @Trantype = 67
BEGIN
	SET @SQL = '

	USE ' + @DBNameQ + ' 
   Update [Order] set OrderStatusID=' + CAST(@OrderStatusID AS NVARCHAR(100)) + ' 
   where 
   ID=' + CAST(@OrderID AS NVARCHAR(100)) + '
   and CustomerID= ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
   and CompanyID=' + cast(@CompanyID AS NVARCHAR(25)) + '

	'



	/* Select  @SQL */
	EXEC SP_EXECUTESQL @SQL
END



/* teklif detayında satır silme işlemi - kemmarket (OrderID ye göre ve detaydaki satır ID'sine göre siler) */
/* TRANTYPE 68 - Teklif satırı silme (OrderID + OrderDetailID), sonra silindi mi kontrolü (ErrCode).
   NOT: "DELETE FROM OrderDetail (NOLOCK)" sözdizimi hatası verir; bu Trantype orijinalde de hiç çalışmıyor (testte doğrulandı).
        İşlevi değiştirmemek için düzeltilmedi. Ayrıca sahiplik kontrolü yok (IDOR). */
IF @Trantype = 68
BEGIN
	SET @SQL = '
	USE ' + @DBNameQ + ' 
	DELETE FROM OrderDetail (NOLOCK) 
	WHERE OrderID=' + CAST(@OrderID AS NVARCHAR(100)) + ' AND ID=' + CAST(@OrderDetailID AS NVARCHAR(100)) + '

	select iif(count(*)=0,0,1) as ErrCode 
	from OrderDetail (NOLOCK) 
	WHERE OrderID=' + CAST(@OrderID AS NVARCHAR(100)) + ' AND ID=' + CAST(@OrderDetailID AS NVARCHAR(100)) + '	
	'



	EXEC SP_EXECUTESQL @SQL
END



/* TRANTYPE 69 - Teklif satırlarını CartDetailTemp üzerinden sepete aktarır ve teklifi kapatır. */
IF @Trantype = 69
BEGIN
	SET @SQL = '
	USE ' + @DBNameQ + ' 
	DECLARE @CartID INT
	SET @CartID=IDENT_CURRENT(''Cart'')
	insert into cartdetailtemp (Barcode,ProductCode,ProductVariationCode,Quantity,Price,CustomerID,ProductID,CartID,ProductNote)
	select distinct ProductVariation.Barcode,Product.ProductCode+'' ''+ProductLanguage.ProductName as ProductCode,ProductVariation.ProductVariationCode,Orderdetail.Quantity,0 as Price,''' + cast(@CustomerID AS NVARCHAR(500)) + ''' as CustomerID,Orderdetail.ProductID,@CartID as CartID,Orderdetail.productNote from OrderDetail  (NOLOCK) 
	inner join Product (NOLOCK)  on Product.ProductID=OrderDetail.ProductID
	inner join ProductLanguage (NOLOCK)  on Product.ProductID=ProductLanguage.ProductID and LanguageCode=''' + @LanguageCodeS + '''
	inner join ProductVariation (NOLOCK)  on OrderDetail.ProductVariationID=ProductVariation.ProductVariationID
	where OrderID=' + CAST(@OrderID AS NVARCHAR(100)) + '

	exec ' + @DBNameQ + 
		'.dbo.[_ServiceImportCart] @TranType=12 ,@CustomerID= ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''

	update [order] set [close]=1 where ID=' + cast(@OrderID AS NVARCHAR(50)) + '

	'



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 70 - Sipariş yazdırma özeti (firma, tutar, iskonto) ve satırlar.
   NOT: Müşteri filtresi yok (IDOR). */
IF @Trantype = 70
BEGIN
	SET @SQL = '
	USE ' + @DBNameQ + ' 

	SELECT
	FORMAT(o.OrderDate,''dd/MM/yyyy'') as SendingDate,
	FORMAT(o.OrderDate,''HH:mm'') as SendingTime,
	o.ID as OrderID,
	o.OrderReferenceNo as OrderReferenceNo,
	UserAccount.Firstname as CustomerName,
	Company.CompanyCode as CompanyCode,
	Company.CompanyName as CompanyName,
	o.DeliveryAddress as DeliveryAddress,
	SUM(OrderDetail.Price*OrderDetail.Quantity*OrderDetail.ExchangePrice) as Total,
	SUM(OrderDetail.Price*OrderDetail.Quantity*OrderDetail.ExchangePrice)-o.Total as TotalDiscount,
	o.Total as GeneralTotal
	From [Order] o (NOLOCK) 
	INNER JOIN Company (NOLOCK)  on Company.CompanyID= o.CompanyID
	LEFT JOIN UserAccount (NOLOCK)  on UserAccount.UserAccountID=o.UserAccountID
	INNER JOIN OrderDetail (NOLOCK)  on OrderDetail.OrderID=o.ID
	where o.ID=' + CAST(@OrderID AS NVARCHAR(100)) + 
		'
	Group BY o.OrderDate,o.ID,o.OrderReferenceNo,UserAccount.Firstname,Company.CompanyCode,Company.CompanyName,o.DeliveryAddress,o.Total




	select isnull(BrandLanguage.BrandName,'''') as Brand, Product.ProductCode,Product.ProductShortCode,Product.StockNumber,Product.StockNumber as NetStockNumber,OrderDetail.Price as UnitPrice,OrderDetail.Quantity,OrderDetail.Discount1,ProductLanguage.ProductName from [Order] o 
	inner join OrderDetail on o.ID=OrderDetail.OrderID
	inner join Product on Product.ProductID=OrderDetail.ProductID
	inner join ProductLanguage on Product.ProductID=ProductLanguage.ProductID and LanguageCode=''' + @LanguageCodeS + '''
	left join BrandLanguage on BrandLanguage.BrandID=Product.BrandID and BrandLanguage.LanguageCode=''' + @LanguageCodeS + '''
	where OrderID=' + CAST(@OrderID AS NVARCHAR(100)) + '



	'



	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END



/* TRANTYPE 71 - Firmanın bu yılki ve bu ayki toplam alım adedi ve cirosu. */
IF @Trantype = 71
BEGIN
	SET @SQL = '
use ' + @DBNameQ + ';


DECLARE @CurrencyID INT = 0



SET @CurrencyID = (
		SELECT TOP 1 isnull(CompanycurrencyID, 1)
		FROM Company (NOLOCK) 
		WHERE CompanyID = ''' + CAST(@CompanyId AS NVARCHAR(max)) + '''
		);

		'
	SET @SQL += 
		'

SELECT DISTINCT YEAR(GETDATE()) AS "CurrentYear"
	,SUM(Quantity) OVER (PARTITION BY Year(InvoiceOrderDate)) YearlyPurchase
	,cast(sum(CAST(InvoiceOrderDetail.Price / IIF(Currency.CurrencyID = CurrencyToChange.CurrencyID, 1, CurrencyToChange.SalePrice / Currency.SalePrice) AS DECIMAL(18, 6)) /*ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1)*InvoiceOrderDetail.Price  */ * InvoiceOrderDetail.Quantity * (1 - isnull(InvoiceOrderDetail.Discount1, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount2, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount3, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount4, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount5, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount6, 0) / 100) * (1 - isnull([Invoiceorder].Discount1, 0) / 100) * (1 - isnull([Invoiceorder].Discount2, 0) / 100) * (1 - isnull([Invoiceorder].Discount3, 0) / 100) * (1 - isnull([Invoiceorder].Discount4, 0) / 100) * (1 - isnull([Invoiceorder].Discount5, 0) / 100)) OVER (PARTITION BY Year(InvoiceOrderDate)
			) AS DECIMAL(18, 2)) + cast(sum(ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1) * InvoiceOrderDetail.Price * InvoiceOrderDetail.Quantity * (InvoiceOrderDetail.TaxRatio / 100) * (1 - isnull(InvoiceOrderDetail.Discount1, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount2, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount3, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount4, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount5, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount6, 0) / 100) * (1 - isnull([Invoiceorder].Discount1, 0) / 100) * (1 - isnull([Invoiceorder].Discount2, 0) / 100) * (1 - isnull([Invoiceorder].Discount3, 0) / 100) * (1 - isnull([Invoiceorder].Discount4, 0) / 100) * (1 - isnull([Invoiceorder].Discount5, 0) / 100)) OVER (PARTITION BY Year(InvoiceOrderDate)) AS DECIMAL(18, 2)) AS YearlyGiro
	,Currency.CurrencyToken as CurrencyToken
	,''ADET'' AS PackageName
	,CASE MONTH(GETDATE())
		WHEN 1
			THEN ''Ocak''
		WHEN 2
			THEN ''Şubat''
		WHEN 3
			THEN ''Mart''
		WHEN 4
			THEN ''Nisan''
		WHEN 5
			THEN ''Mayıs''
		WHEN 6
			THEN ''Haziran''
		WHEN 7
			THEN ''Temmuz''
		WHEN 8
			THEN ''Ağustos''
		WHEN 9
			THEN ''Eylül''
		WHEN 10
			THEN ''Ekim''
		WHEN 11
			THEN ''Kasım''
		WHEN 12
			THEN ''Aralık''
		END AS "CurrentMonth"


FROM InvoiceOrder (NOLOCK) 
INNER JOIN InvoiceOrderDetail (NOLOCK)  ON InvoiceOrderDetail.InvoiceOrderID = InvoiceOrder.ID
INNER JOIN Currency (NOLOCK) ON ISNULL(InvoiceOrderDetail.CurrencyID, 1) = Currency.CurrencyID
INNER JOIN Product (NOLOCK)  ON Product.ProductID = InvoiceOrderDetail.ProductID
LEFT JOIN Currency AS CurrencyToChange  (NOLOCK) ON currencytochange.CurrencyID = @CurrencyID
WHERE CompanyID = ''' 
		+ CAST(@CompanyId AS NVARCHAR(max)) + '''
	AND Year(GETDATE()) = Year(InvoiceOrderDate)

'
	SET @SQL += 
		'
SELECT DISTINCT 
	
	SUM(Quantity) OVER (PARTITION BY Month(InvoiceOrderDate)) MonthlyPurchase
	,cast(sum(CAST(InvoiceOrderDetail.Price / IIF(Currency.CurrencyID = CurrencyToChange.CurrencyID, 1, CurrencyToChange.SalePrice / Currency.SalePrice) AS DECIMAL(18, 6)) /*ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1)*InvoiceOrderDetail.Price  */ * InvoiceOrderDetail.Quantity * (1 - isnull(InvoiceOrderDetail.Discount1, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount2, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount3, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount4, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount5, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount6, 0) / 100) * (1 - isnull([Invoiceorder].Discount1, 0) / 100) * (1 - isnull([Invoiceorder].Discount2, 0) / 100) * (1 - isnull([Invoiceorder].Discount3, 0) / 100) * (1 - isnull([Invoiceorder].Discount4, 0) / 100) * (1 - isnull([Invoiceorder].Discount5, 0) / 100)) OVER (PARTITION BY Month(InvoiceOrderDate)
			) AS DECIMAL(18, 2)) + cast(sum(ISNULL(InvoiceOrderDetail.ExchangePrice, 1) / ISNULL(InvoiceOrderDetail.ExchangePriceToChange, 1) * InvoiceOrderDetail.Price * InvoiceOrderDetail.Quantity * (InvoiceOrderDetail.TaxRatio / 100) * (1 - isnull(InvoiceOrderDetail.Discount1, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount2, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount3, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount4, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount5, 0) / 100) * (1 - isnull(InvoiceOrderDetail.Discount6, 0) / 100) * (1 - isnull([Invoiceorder].Discount1, 0) / 100) * (1 - isnull([Invoiceorder].Discount2, 0) / 100) * (1 - isnull([Invoiceorder].Discount3, 0) / 100) * (1 - isnull([Invoiceorder].Discount4, 0) / 100) * (1 - isnull([Invoiceorder].Discount5, 0) / 100)) OVER (PARTITION BY Month(InvoiceOrderDate)) AS DECIMAL(18, 2)) AS MonthlyGiro
FROM InvoiceOrder (NOLOCK) 
INNER JOIN InvoiceOrderDetail  (NOLOCK) ON InvoiceOrderDetail.InvoiceOrderID = InvoiceOrder.ID
INNER JOIN Currency  (NOLOCK) ON ISNULL(InvoiceOrderDetail.CurrencyID, 1) = Currency.CurrencyID
INNER JOIN Product  (NOLOCK) ON Product.ProductID = InvoiceOrderDetail.ProductID
LEFT JOIN Currency AS CurrencyToChange (NOLOCK)  ON currencytochange.CurrencyID = @CurrencyID
WHERE CompanyID =  ''' 
		+ CAST(@CompanyId AS NVARCHAR(max)) + '''
	AND MONTH(GETDATE())  = MONTH(InvoiceOrderDate)
	and YEAR(GETDATE()) =YEAR(InvoiceOrderDate)

'



	/* Onur ekledi, and YEAR(GETDATE()) =YEAR(InvoiceOrderDate) burası yoktu , aylık alım toplam alımı getiriyordu. */
	EXEC SP_EXECUTESQL @SQL
		/* select @SQL */
END

/* teklif güncelleme. ismail 12.11.25 */
/* TRANTYPE 72 - Teklif satırında birim fiyat ve miktarı günceller, teklifi 'cevap bekliyor' (12) durumuna çeker. */
IF @Trantype=72
BEGIN
	/* GÜVENLİK: @Quantity NVARCHAR olduğu halde SQL'e sayı olarak (tırnaksız) ekleniyordu -> SQL injection.
	   Sadece sayısal değer kabul edilir; geçersiz değer orijinalde de sözdizimi hatası veriyordu. NULL davranışı aynı. */
	IF @Quantity IS NOT NULL
		AND (TRY_CONVERT(FLOAT, @Quantity) IS NULL OR @Quantity COLLATE Latin1_General_BIN LIKE N'%[^0-9eE.+ -]%')
	BEGIN
		RAISERROR (N'Geçersiz Quantity değeri.', 16, 1)
		RETURN
	END

	/* sadece teklif siparişlerini manipüle edebilsin. */
	/* teklif onaylandıysa (OrderStatusID = 13) manipüle edemesin. */
	/* bir müşteri başka bir müşterinin teklifini manipüle edemesin. */
	SET @SQL='
	use ' + @DBNameQ + ';
	UPDATE od
	SET
    od.Price = CAST((' + CAST(@UnitPrice AS NVARCHAR(100)) + ' / od.ExchangePrice) * od.ExchangePriceToChange AS DECIMAL(18,6)),
    od.Quantity = ' + CAST(@Quantity AS NVARCHAR(100)) + '
	FROM OrderDetail od
	INNER JOIN [Order] o ON od.OrderID = o.ID
	WHERE od.ID = ' + CAST(@OrderDetailID AS NVARCHAR(100)) + '
	  AND o.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
	  AND o.OrderStatusID IN (11,12,14)
  '
	
	/* teklif güncellenince teklif cevap bekliyor durumuna çek */
	SET @SQL+='
	UPDATE [Order]
	SET
	OrderStatusID = 12
	where ID='+CAST(@OrderID AS NVARCHAR(100))+' and CustomerID= ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
	'
	exec SP_EXECUTESQL @SQL
	/* select @SQL */
END

/* bakiye siparişte iptal talebi oluşturma. ismail 25.12.25 */
/* TRANTYPE 73 - Sipariş satırı için iptal talebi (CancelStatusID) oluşturur.
   NOT: @CancelStatusID NVARCHAR(1) tırnaksız eklenir; 1 karakterle anlamlı injection yapılamaz, not olarak bırakıldı. */
IF @Trantype=73
BEGIN
        SET @SQL='
        use ' + @DBNameQ + ';
        UPDATE od
        SET
    od.CancelStatusID = ' + CAST(@CancelStatusID AS NVARCHAR(1)) + '
        FROM OrderDetail od
        INNER JOIN [Order] o ON od.OrderID = o.ID
        WHERE od.ID = ' + CAST(@OrderDetailID AS NVARCHAR(100)) + '
          AND o.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
  '
        exec SP_EXECUTESQL @SQL
        /* select @SQL */
END

/* sipariş durumları */
/* TRANTYPE 223 - Dile göre sipariş durumları listesi. */
IF @Trantype=223
BEGIN
        SET @SQL='
			use ' + @DBNameQ + ';
			select OrderStatusID, Name as OrderStatusName from orderStatusLanguage
			where LanguageCode=''' + @LanguageCodeS + '''
		'
        exec SP_EXECUTESQL @SQL
        /* select @SQL */
END

/* orderReferenceNo ile siparişe ait ürün kodu ve adet listesini döner */
/* TRANTYPE 224 - Referans numarasına göre siparişin ürün kodu, varyasyon kodu ve adetleri.
   NOT: Müşteri filtresi yok; referans no bilen herkes satırları görebilir (IDOR). */
IF @Trantype=224
BEGIN
        SET @SQL='
			use ' + @DBNameQ + ';
			select p.ProductCode, pv.ProductVariationCode, od.Quantity from orderDetail od
			inner join [order] o on o.Id = od.orderId
			inner join product p on p.productId = od.productId
			inner join productVariation pv on pv.productVariationId = od.productVariationId
			where o.orderReferenceNo = ''' + REPLACE(@OrderReferenceNo, '''', '''''') + '''
		'
        exec SP_EXECUTESQL @SQL
        /* select @SQL */
END

/* müşteri teklif onaylar */
/* TRANTYPE 225 - Müşteri teklifi onaylar: seçilmeyen satırların miktarı 0 yapılır, sipariş durumu güncellenir, etkilenen satır sayısı döner.
   NOT: OrderDetailIDList'teki satırların bu müşterinin teklifine ait olduğu kontrol edilmiyor (IDOR). */
IF @Trantype=225
BEGIN
	/* GÜVENLİK: @OrderDetailIDList 'IN (...)' içine doğrudan ekleniyordu -> SQL injection.
	   Sadece rakam, virgül ve boşluk kabul edilir; başka karakter orijinalde de sözdizimi hatası veriyordu. */
	IF ISNULL(@OrderDetailIDList, N'') COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	BEGIN
		RAISERROR (N'Geçersiz OrderDetailIDList değeri.', 16, 1)
		RETURN
	END

        SET @SQL='
			use ' + @DBNameQ + ';

			'
            /* teklif onayda seçilmeyen ürünlerde quantityler 0 yapılarak teklif toplamından çıkarılr */
            IF (isnull(@OrderDetailIDList,'') <> '')
				SET @SQL+='        
					UPDATE OrderDetail
					SET Quantity=0
					WHERE Id in (' + @OrderDetailIDList + ')
				'
            SET @SQL+='

			update [order]
			set orderStatusId = ' + CAST(@OrderStatusID AS NVARCHAR(10)) + '
			where customerId = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			and orderReferenceNo = ''' + REPLACE(@OrderReferenceNo, '''', '''''') + '''

			select @@rowcount as Result
		'
        exec SP_EXECUTESQL @SQL
        /* select @SQL */
END

/* müşteri onaylı teklifi siparişe dönüştürür */
/* TRANTYPE 226 - Müşterinin onaylı teklifinin satırlarını (siparişe dönüştürmek için) döner. */
IF @Trantype=226
BEGIN
        SET @SQL='
			use ' + @DBNameQ + ';
			select p.ProductCode, pv.ProductVariationCode, od.Quantity from orderDetail od
			inner join [order] o on o.Id = od.orderId
			inner join product p on p.productId = od.productId
			inner join productVariation pv on pv.productVariationId = od.productVariationId
			where customerId = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
			and orderReferenceNo = ''' + REPLACE(@OrderReferenceNo, '''', '''''') + '''
		'
        exec SP_EXECUTESQL @SQL
        /* select @SQL */
END

/* TRANTYPE 9 - Müşterinin son 5 siparişi veya referans no ile arama. Zaten parametreli ve güvenli; değiştirilmedi. */
IF @Trantype = 9
BEGIN
    IF DB_ID(@DBName) IS NULL
    BEGIN
        RAISERROR(N'Geçersiz veritabanı adı: %s', 16, 1, @DBName);
        RETURN;
    END

    SET @OrderReferenceNo = NULLIF(LTRIM(RTRIM(@OrderReferenceNo)), N'');

    DECLARE @Where NVARCHAR(MAX) = N'WHERE O.CustomerID = @CustomerID';

    IF @OrderReferenceNo IS NOT NULL
        SET @Where += N' AND O.OrderReferenceNo LIKE N''%'' + @OrderReferenceNo + N''%''';

    SET @SQL = N'USE ' + QUOTENAME(@DBName) + N';

SELECT ' + CASE WHEN @OrderReferenceNo IS NULL THEN N'TOP (5) ' ELSE N'' END + N'
       O.OrderReferenceNo
      ,CONVERT(VARCHAR(10), O.OrderDate, 104) AS OrderDate   /* dd.MM.yyyy */
      ,OS.Name
      ,O.Total
      ,O.ShippingNumber
FROM dbo.[Order] O
INNER JOIN dbo.OrderStatus OS ON O.OrderStatusID = OS.ID
' + @Where + N'
ORDER BY O.OrderDate DESC, O.ID DESC;';

    EXEC sys.sp_executesql
         @SQL
        ,N'@OrderReferenceNo NVARCHAR(50), @CustomerID NVARCHAR(150)'
        ,@OrderReferenceNo = @OrderReferenceNo
        ,@CustomerID       = @CustomerID;
END
GO